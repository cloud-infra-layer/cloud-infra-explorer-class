module ResourcesHelper
  METADATA_LABELS = {
    "ec2" => {
      "instance_type" => "Instance type",
      "state" => "State",
      "cpu_utilization_pct" => "CPU %",
      "estimated_monthly_cost_usd" => "Est. monthly USD"
    },
    "s3" => {
      "creation_date" => "Created",
      "size_bytes" => "Size (bytes)",
      "object_count" => "Objects"
    },
    "rds" => {
      "engine" => "Engine",
      "engine_version" => "Version",
      "instance_class" => "Class",
      "status" => "Status",
      "multi_az" => "Multi-AZ",
      "storage_gb" => "Storage (GB)",
      "estimated_monthly_cost_usd" => "Est. monthly USD"
    },
    "bedrock" => {
      "provider_name" => "Model provider",
      "lifecycle_status" => "Lifecycle",
      "input_modalities" => "Inputs",
      "estimated_monthly_cost_usd" => "Est. monthly USD"
    }
  }.freeze

  SERVICE_LABELS = {
    "ec2" => "EC2",
    "s3" => "S3",
    "rds" => "RDS",
    "bedrock" => "Bedrock"
  }.freeze

  PROVIDER_LABELS = {
    "aws" => "AWS"
  }.freeze

  COST_SERIES_COLORS = {
    "Amazon Elastic Compute Cloud - Compute" => "#175bb5",
    "Amazon Relational Database Service" => "#0f7b6c",
    "Amazon Simple Storage Service" => "#c27803",
    "Amazon Bedrock" => "#7c3aed"
  }.freeze

  COST_SERIES_FALLBACK_COLORS = %w[
    #2563eb
    #059669
    #d97706
    #dc2626
    #0891b2
    #4f46e5
    #be185d
    #65a30d
    #9333ea
    #475569
  ].freeze

  COST_SERIES_SHORT_LABELS = {
    "Amazon Elastic Compute Cloud - Compute" => "EC2",
    "Amazon Relational Database Service" => "RDS",
    "Amazon Simple Storage Service" => "S3",
    "Amazon Bedrock" => "Bedrock",
    "Amazon Simple Notification Service" => "SNS",
    "Amazon Simple Queue Service" => "SQS",
    "AmazonCloudWatch" => "CloudWatch",
    "AWS Cost Explorer" => "Cost Explorer",
    "AWS Data Transfer" => "Data Transfer",
    "AWS Glue" => "Glue",
    "AWS Key Management Service" => "KMS",
    "AWS Secrets Manager" => "Secrets Manager"
  }.freeze

  COST_RANGE_OPTIONS = [
    [ "3M", "3M" ],
    [ "6M", "6M" ],
    [ "1Y", "1Y" ],
    [ "YTD", "YTD" ],
    [ "Max", "MAX" ]
  ].freeze

  def category_label(key_or_service)
    key = key_or_service.to_s
    return Resource::CATEGORIES.fetch(key).fetch(:label) if Resource::CATEGORIES.key?(key)

    category = Resource.category_for_service(key)
    return Resource::CATEGORIES.fetch(category).fetch(:label) if category

    key.to_s
  end

  def category_description(key)
    Resource::CATEGORIES.dig(key.to_s, :description).to_s
  end

  def service_label(service)
    SERVICE_LABELS.fetch(service.to_s) { service.to_s }
  end

  def provider_label(provider)
    PROVIDER_LABELS.fetch(provider.to_s) { provider.to_s.upcase }
  end

  def resource_metadata_entries(resource)
    metadata = resource.metadata || {}
    fields = METADATA_LABELS.fetch(resource.service, {})
    entries = [ [ "Resource ID", resource.resource_id ] ]
    entries + fields.filter_map do |key, label|
      [ label, metadata[key] ] if metadata[key].present?
    end
  end

  CATEGORY_ICON_PATHS = {
    "compute" => "M4 6h16v10H4V6Zm2 12h12v2H6v-2Z",
    "storage" => "M4 7a3 3 0 0 1 3-3h10a3 3 0 0 1 3 3v2H4V7Zm0 4h16v2H4v-2Zm0 4h16v2a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3v-2Z",
    "databases" => "M12 3c-4.4 0-8 1.6-8 3.5S7.6 10 12 10s8-1.6 8-3.5S16.4 3 12 3Zm-8 7.2V14c0 1.9 3.6 3.5 8 3.5s8-1.6 8-3.5v-3.8c-1.7 1.2-4.7 1.8-8 1.8s-6.3-.6-8-1.8Zm0 5.5V19c0 1.9 3.6 3.5 8 3.5s8-1.6 8-3.5v-3.3c-1.7 1.2-4.7 1.8-8 1.8s-6.3-.6-8-1.8Z",
    "ai" => "M12 2 9.5 8.5 3 9.5l5 4.2L6.5 20 12 16.8 17.5 20 16 13.7l5-4.2-6.5-1L12 2Z"
  }.freeze

  def category_icon(key)
    path = CATEGORY_ICON_PATHS.fetch(key.to_s) { "M12 4a8 8 0 1 1 0 16 8 8 0 0 1 0-16Z" }
    tag.svg(viewBox: "0 0 24 24", "aria-hidden": true, focusable: "false") do
      tag.path(d: path, fill: "currentColor")
    end
  end

  def cost_series_color(service_code, index: nil)
    COST_SERIES_COLORS.fetch(service_code) do
      offset = index || service_code.to_s.bytes.sum
      COST_SERIES_FALLBACK_COLORS[offset % COST_SERIES_FALLBACK_COLORS.size]
    end
  end

  def cost_series_short_label(service_code)
    COST_SERIES_SHORT_LABELS.fetch(service_code) { service_code.to_s }
  end

  def self.cost_series_legend_label_for(service_code, provider: "aws")
    provider_text = PROVIDER_LABELS.fetch(provider.to_s) { provider.to_s.upcase }
    short = COST_SERIES_SHORT_LABELS.fetch(service_code) { service_code.to_s.strip }
    return short if short.start_with?("#{provider_text} ")
    return "#{provider_text} #{short.delete_prefix('Amazon ')}" if short.start_with?("Amazon ")
    return "#{provider_text} #{short.delete_prefix('Amazon')}" if short.start_with?("Amazon")

    "#{provider_text} #{short}"
  end

  def cost_series_legend_label(service_code, provider: "aws")
    ResourcesHelper.cost_series_legend_label_for(service_code, provider: provider)
  end

  def safe_console_url(resource)
    raw = resource.console_url.to_s.strip
    return nil if raw.empty?

    uri = URI.parse(raw)
    uri.is_a?(URI::HTTPS) && uri.host.present? ? uri.to_s : nil
  rescue URI::InvalidURIError
    nil
  end

  def resource_inline_summary(resource)
    meta = resource.metadata || {}
    parts = case resource.service
    when "ec2"
      cpu = meta["cpu_utilization_pct"].present? ? "#{meta['cpu_utilization_pct']}% CPU" : nil
      cost = meta["estimated_monthly_cost_usd"].present? ? "$#{meta['estimated_monthly_cost_usd']}/mo" : nil
      [ meta["instance_type"], meta["state"], cpu, cost ]
    when "rds"
      engine = [ meta["engine"], meta["engine_version"] ].compact_blank.join(" ")
      az = case meta["multi_az"].to_s
      when "true" then "Multi-AZ"
      when "false" then "Single-AZ"
      end
      cost = meta["estimated_monthly_cost_usd"].present? ? "$#{meta['estimated_monthly_cost_usd']}/mo" : nil
      [ engine.presence, meta["instance_class"], az, cost ]
    when "s3"
      objects = meta["object_count"].present? ? "#{ActiveSupport::NumberHelper.number_to_delimited(meta['object_count'].to_i)} objects" : nil
      size = meta["size_bytes"].present? ? ActiveSupport::NumberHelper.number_to_human_size(meta["size_bytes"].to_i) : nil
      [ objects, size ]
    when "bedrock"
      cost = meta["estimated_monthly_cost_usd"].present? ? "$#{meta['estimated_monthly_cost_usd']}/mo" : nil
      [ meta["provider_name"], meta["lifecycle_status"], cost ]
    else
      []
    end
    parts.compact_blank.join(" · ")
  end

  def format_stack_cost_summary(cost_summary)
    return "No member cost estimates" if cost_summary[:estimated_count].zero?

    base = "$#{format('%.2f', cost_summary[:total_usd])}/mo est."
    if cost_summary[:unestimated_count].positive?
      "#{base} · #{cost_summary[:unestimated_count]} unestimated"
    else
      base
    end
  end

  def active_inventory_filter_tokens(
    listing_filters:,
    selected_categories:,
    category_filter_active:,
    service:,
    selected_group:,
    selected_region:,
    selected_health:,
    visibility:,
    pinned_only:
  )
    tokens = []
    if selected_group
      tokens << {
        dimension: "Group",
        label: selected_group.name,
        remove_params: listing_filters.except(:group_id),
        aria_label: "Remove Group #{selected_group.name} filter"
      }
    end
    if service.present?
      tokens << {
        dimension: "Service",
        label: service_label(service),
        remove_params: listing_filters.except(:service),
        aria_label: "Remove Service #{service_label(service)} filter"
      }
    elsif category_filter_active
      selected_categories.each do |cat|
        remaining = selected_categories - [ cat ]
        next_params = listing_filters.except(:category, :categories)
        if remaining.size == 1
          next_params = next_params.merge(category: remaining.first)
        elsif remaining.size > 1
          next_params = next_params.merge(categories: remaining)
        end
        tokens << {
          dimension: "Category",
          label: category_label(cat),
          remove_params: next_params,
          aria_label: "Remove Category #{category_label(cat)} filter"
        }
      end
    end
    if selected_region.present?
      tokens << {
        dimension: "Region",
        label: selected_region,
        remove_params: listing_filters.except(:region),
        aria_label: "Remove Region #{selected_region} filter"
      }
    end
    if selected_health == "at_risk"
      tokens << {
        dimension: "Health",
        label: "At risk",
        remove_params: listing_filters.except(:health),
        aria_label: "Remove Health At risk filter"
      }
    end
    if visibility != "all"
      tokens << {
        dimension: "Visibility",
        label: visibility.capitalize,
        remove_params: listing_filters.except(:visibility),
        aria_label: "Remove Visibility #{visibility} filter"
      }
    end
    if pinned_only
      tokens << {
        dimension: "Pinned",
        label: "Only pinned",
        remove_params: listing_filters.except(:pinned),
        aria_label: "Remove Pinned filter"
      }
    end
    tokens
  end
end
