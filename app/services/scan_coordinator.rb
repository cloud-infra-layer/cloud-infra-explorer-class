class ScanCoordinator
  RESOURCE_TYPES = Resource::SERVICES.freeze
  COST_SYNC_COOLDOWN = 12.hours
  COST_LOOKBACK_MONTHS = 11
  SAFE_FAILURE = {
    "resource_type" => "connection",
    "code" => "discovery_failed",
    "message" => "Resource discovery could not be completed."
  }.freeze

  def initialize(
    environment:,
    adapter: CloudProvider::Adapter.new,
    sync_factory: ->(environment) { ResourceSync.new(environment: environment) },
    cost_sync_factory: ->(environment) { CostSync.new(environment: environment) },
    credentials_resolver: CloudProvider::AwsCredentials.new,
    existing_scan: nil
  )
    @environment = environment
    @adapter = adapter
    @sync_factory = sync_factory
    @cost_sync_factory = cost_sync_factory
    @credentials_resolver = credentials_resolver
    @existing_scan = existing_scan
  end

  def call(resource_types: Resource::SERVICES.dup, sync_costs: false, reconcile: false)
    unless @environment.is_a?(Environment) && @environment.persisted?
      raise ArgumentError, "A persisted environment is required."
    end
    unless resource_types.is_a?(Array) && resource_types.any? &&
        resource_types.uniq == resource_types && resource_types.all? { |type| RESOURCE_TYPES.include?(type) }
      raise ArgumentError, "Select unique supported resource types."
    end

    scan = @existing_scan || @environment.scans.create!(resource_types: resource_types, started_at: Time.current)

    begin
      credentials = resolve_credentials
      if credentials.is_a?(Hash) && credentials[:error]
        fail_scan(scan, credentials[:error])
        return scan
      end

      refresh_enabled_regions(credentials)
      context = {
        provider: @environment.provider,
        regions: @environment.scan_regions,
        resource_types: resource_types,
        account_wide: true
      }
      context[:credentials] = credentials if credentials

      result = @adapter.list_resources(context)
      resources, errors, verified_regions = validate_result(result, resource_types)

      failed_types = errors.map { |error| error.fetch("resource_type") }
      successful_types = failed_types.include?("connection") ? [] : resource_types - failed_types
      successful_resources = resources.select { |resource| successful_types.include?(resource_service(resource)) }

      # Identify any regions that already hold stored resources but did not verify during this scan
      # so we preserve them rather than silently wiping stored inventory/personalization.
      region_warnings = region_denial_warnings(successful_types, verified_regions)

      # Discovery errors never erase stored inventory, and failed services
      # must never write partially discovered resources.
      counts = sync_resources(successful_resources, reconcile ? successful_types : nil, verified_regions)
      cost_errors = sync_costs ? run_cost_sync(credentials) : []
      all_errors = errors + region_warnings + cost_errors

      status = if errors.empty? && region_warnings.empty? && cost_errors.empty?
        "completed"
      elsif successful_types.empty?
        "failed"
      else
        "partial"
      end

      update_connection_status(status, all_errors)
      finish(scan, status: status, discovered: successful_resources.size, counts: counts, errors: all_errors)
    rescue ResourceSync::Error => error
      fail_scan(scan, { "resource_type" => "persistence", "code" => error.code, "message" => error.message })
    rescue StandardError
      # Avoid leaking raw SDK exceptions, request data, or credentials into scan history.
      fail_scan(scan, SAFE_FAILURE)
    end

    scan
  end

  private

  def fail_scan(scan, error)
    update_connection_status("failed", [ error ])
    finish(scan, status: "failed", discovered: 0, counts: { created: 0, updated: 0 }, errors: [ error ])
  end

  def resolve_credentials
    @credentials_resolver.for_environment(@environment)
  rescue *CloudProvider::Adapter::CREDENTIAL_ERRORS
    { error: { "resource_type" => "connection", "code" => "credentials_unavailable",
      "message" => CloudProvider::AwsCredentials::SAFE_MESSAGES.fetch("credentials_unavailable") } }
  rescue Aws::Errors::ServiceError
    { error: { "resource_type" => "connection", "code" => "access_denied",
      "message" => CloudProvider::AwsCredentials::SAFE_MESSAGES.fetch("access_denied") } }
  rescue Seahorse::Client::NetworkingError
    { error: { "resource_type" => "connection", "code" => "network_error",
      "message" => CloudProvider::AwsCredentials::SAFE_MESSAGES.fetch("network_error") } }
  end

  def sync_resources(resources, reconcile_services, verified_regions = nil)
    sync = @sync_factory.call(@environment)
    if reconcile_services.present? && verified_regions
      sync.call(resources: resources, reconcile_services: reconcile_services, reconcile_regions: verified_regions)
    elsif reconcile_services.present?
      sync.call(resources: resources, reconcile_services: reconcile_services)
    else
      sync.call(resources: resources)
    end
  end

  def region_denial_warnings(successful_types, verified_regions)
    return [] unless verified_regions

    successful_types.filter_map do |service|
      next if service == "s3"

      verified = Array(verified_regions[service])
      stored_missing = @environment.resources
        .where(provider: @environment.provider, service: service)
        .where.not(region: [ nil, *verified ])
        .distinct
        .order(:region)
        .pluck(:region)
      next if stored_missing.empty?

      noun = stored_missing.one? ? "that region were" : "those regions were"
      {
        "resource_type" => service,
        "code" => "region_access_denied",
        "message" => "AWS denied read access in #{stored_missing.join(', ')}. Previously stored resources in #{noun} preserved."
      }
    end
  end

  def refresh_enabled_regions(credentials)
    return unless credentials && @credentials_resolver.respond_to?(:discover_enabled_regions)

    control_region = ENV["AWS_REGION"].to_s.strip
    control_region = "us-east-1" if control_region.empty?
    discovered = @credentials_resolver.discover_enabled_regions(
      credentials: credentials,
      region: control_region
    )
    return if discovered.blank? || discovered == @environment.enabled_regions

    @environment.update!(enabled_regions: discovered, region: discovered.first)
  rescue StandardError
    nil
  end

  def run_cost_sync(credentials)
    if @environment.last_cost_synced_at.present? && @environment.last_cost_synced_at > COST_SYNC_COOLDOWN.ago
      return []
    end

    today = Date.current
    end_date = (today + 1.day).iso8601
    start_date = (today.beginning_of_month << COST_LOOKBACK_MONTHS).iso8601

    cost_result = fetch_costs(start_date, end_date, credentials)
    cost_errors = normalize_cost_errors(cost_result)

    # New accounts may have less than 12 months of Cost Explorer history; fall back to current month.
    if cost_errors.any? { |error| error["code"] == "cost_unavailable" }
      fallback_result = fetch_costs(today.beginning_of_month.iso8601, end_date, credentials)
      fallback_errors = normalize_cost_errors(fallback_result)
      if fallback_errors.empty?
        cost_result = fallback_result
        cost_errors = []
      end
    end

    return cost_errors if cost_errors.any?

    costs = Array(cost_result[:costs] || cost_result["costs"])
    @cost_sync_factory.call(@environment).call(costs: costs)
    @environment.update!(last_cost_synced_at: Time.current)
    []
  rescue CostSync::Error => error
    [ { "resource_type" => "cost", "code" => error.code, "message" => error.message } ]
  rescue StandardError
    [ { "resource_type" => "cost", "code" => "cost_sync_failed", "message" => "Cost discovery could not be completed." } ]
  end

  def fetch_costs(start_date, end_date, credentials)
    context = {
      provider: @environment.provider,
      start_date: start_date,
      end_date: end_date,
      granularity: "MONTHLY"
    }
    context[:credentials] = credentials if credentials
    @adapter.list_costs(context)
  end

  def normalize_cost_errors(cost_result)
    Array(cost_result[:errors] || cost_result["errors"]).map do |error|
      error.stringify_keys.slice("resource_type", "code", "message")
    end
  end

  def update_connection_status(status, errors)
    return unless @environment.connected_role?

    connection_error = errors.find { |error| error["resource_type"] == "connection" || error["code"] == "credentials_unavailable" }
    if status == "failed" && connection_error
      @environment.update!(connection_status: "error", last_connection_error: connection_error["message"])
    elsif %w[completed partial].include?(status)
      @environment.update!(connection_status: "connected", last_connection_error: nil)
    end
  end

  def validate_result(result, requested)
    raise ArgumentError unless result.is_a?(Hash)
    resources = result[:resources] || result["resources"]
    errors = result[:errors] || result["errors"]
    raise ArgumentError unless resources.is_a?(Array) && errors.is_a?(Array)

    verified_regions = parse_verified_regions(result[:verified_regions] || result["verified_regions"], requested)

    raw_errors = errors.map do |error|
      raise ArgumentError unless error.is_a?(Hash)
      record = error.stringify_keys
      region = record.delete("region")
      raise ArgumentError unless record.keys.sort == Scan::ERROR_FIELDS.sort &&
        record.values.all? { |value| value.is_a?(String) && value.present? } &&
        (requested + [ "connection" ]).include?(record.fetch("resource_type"))

      if region.present?
        record["message"] = "#{record['message']} (#{region})"
      end
      record
    end

    # Deduplicate multi-region errors by resource_type while preserving region context.
    normalized_errors = raw_errors.group_by { |entry| entry.fetch("resource_type") }.map do |_type, entries|
      first = entries.first.dup
      if entries.size > 1
        first["message"] = entries.map { |entry| entry.fetch("message") }.uniq.join(" ")
      end
      first
    end

    # A connection-wide error invalidates all services, not just one.
    if normalized_errors.any? { |error| error.fetch("resource_type") == "connection" }
      return [ [], normalized_errors, nil ]
    end

    resources.each do |resource|
      raise ArgumentError unless resource.is_a?(Hash) && requested.include?(resource_service(resource))
    end
    [ resources, normalized_errors, verified_regions ]
  end

  def parse_verified_regions(raw_verified, requested)
    return nil if raw_verified.nil?
    raise ArgumentError unless raw_verified.is_a?(Hash)

    raw_verified.each_with_object({}) do |(service, regions), normalized|
      key = service.to_s
      raise ArgumentError unless requested.include?(key) && regions.is_a?(Array) &&
        regions.all? { |region| region.is_a?(String) && !region.strip.empty? }

      normalized[key] = regions
    end
  end

  def resource_service(resource)
    resource[:service] || resource["service"]
  end

  def finish(scan, status:, discovered:, counts:, errors:)
    scan.update!(
      status: status, completed_at: Time.current, discovered_count: discovered,
      created_count: counts.fetch(:created), updated_count: counts.fetch(:updated),
      error_details: errors
    )
  end
end
