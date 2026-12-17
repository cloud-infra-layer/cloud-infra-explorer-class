require "aws-sdk-ec2"
require "aws-sdk-s3"
require "aws-sdk-rds"
require "aws-sdk-bedrock"
require "aws-sdk-cloudwatch"
require "aws-sdk-costexplorer"
require "uri"

module CloudProvider
  class Adapter
    InvalidResource = Class.new(StandardError)
    private_constant :InvalidResource

    CREDENTIAL_ERRORS = [
      Aws::Errors::MissingCredentialsError, Aws::Errors::NoSuchProfileError,
      Aws::Errors::NoSourceProfileError, Aws::Errors::NoSourceCredentialsError,
      Aws::Errors::InvalidLoginToken, Aws::Errors::InvalidSSOToken,
      Aws::Errors::InvalidSSOCredentials, Aws::Errors::InvalidProcessCredentialsPayload
    ].freeze

    ACCESS_DENIED_PATTERNS = %w[AccessDenied AccessDeniedException UnauthorizedOperation AuthorizationError].freeze

    EC2_MONTHLY_USD = {
      "t3.micro" => "7.50",
      "t3.small" => "15.00",
      "t3.medium" => "30.00",
      "t4g.micro" => "6.00",
      "m5.large" => "70.00"
    }.freeze

    RDS_MONTHLY_USD = {
      "db.t4g.micro" => "12.00",
      "db.t3.micro" => "15.00",
      "db.t3.small" => "30.00"
    }.freeze

    # A factory keeps client creation lazy and lets tests avoid real credentials.
    def initialize(
      ec2_client_factory: ->(region, credentials = nil) {
        build_aws_client(Aws::EC2::Client, region: region, credentials: credentials)
      },
      s3_client_factory: ->(region, credentials = nil) {
        build_aws_client(Aws::S3::Client, region: region, credentials: credentials)
      },
      rds_client_factory: ->(region, credentials = nil) {
        build_aws_client(Aws::RDS::Client, region: region, credentials: credentials)
      },
      bedrock_client_factory: ->(region, credentials = nil) {
        build_aws_client(Aws::Bedrock::Client, region: region, credentials: credentials)
      },
      cloudwatch_client_factory: ->(region, credentials = nil) {
        build_aws_client(Aws::CloudWatch::Client, region: region, credentials: credentials)
      },
      cost_explorer_client_factory: ->(credentials = nil) {
        build_aws_client(Aws::CostExplorer::Client, region: "us-east-1", credentials: credentials)
      }
    )
      @ec2_client_factory = ec2_client_factory
      @s3_client_factory = s3_client_factory
      @rds_client_factory = rds_client_factory
      @bedrock_client_factory = bedrock_client_factory
      @cloudwatch_client_factory = cloudwatch_client_factory
      @cost_explorer_client_factory = cost_explorer_client_factory
    end

    def list_resources(connection_context)
      unless connection_context.is_a?(Hash)
        return failure("connection", "invalid_context", "Connection context must be a hash.")
      end

      provider = fetch_context_value(connection_context, :provider)
      types = fetch_context_value(connection_context, :resource_types)
      credentials = fetch_context_value(connection_context, :credentials)
      account_wide = fetch_context_value(connection_context, :account_wide) == true

      regions = resolve_regions(connection_context)
      unless provider == "aws" && regions && types.is_a?(Array) &&
          types.any? && types.all? { |type| type.is_a?(String) && !type.strip.empty? }
        return failure("connection", "invalid_context",
          "Provide provider aws, valid AWS region code(s), and a non-empty array of resource type strings.")
      end

      result = { resources: [], errors: [] }
      unique_types = types.uniq

      if account_wide
        list_account_wide_resources(unique_types, regions, credentials, result)
      else
        region = regions.first
        unique_types.each do |type|
          service_result = discover(type, region, credentials: credentials, filter_s3_region: true)
          result[:resources].concat(service_result[:resources])
          result[:errors].concat(service_result[:errors])
        end
      end

      result
    end

    # Cost Explorer is account/billing data, not inventory. Returns normalized cost rows.
    def list_costs(connection_context)
      unless connection_context.is_a?(Hash)
        return cost_failure("invalid_context", "Connection context must be a hash.")
      end

      provider = fetch_context_value(connection_context, :provider)
      start_date = fetch_context_value(connection_context, :start_date)
      end_date = fetch_context_value(connection_context, :end_date)
      granularity = fetch_context_value(connection_context, :granularity) || "MONTHLY"
      credentials = fetch_context_value(connection_context, :credentials)

      unless provider == "aws" && start_date.is_a?(String) && end_date.is_a?(String) &&
          CostSnapshot::GRANULARITIES.include?(granularity)
        return cost_failure("invalid_context", "Provide provider aws, ISO dates, and DAILY or MONTHLY granularity.")
      end

      client = call_cost_factory(credentials)
      response = client.get_cost_and_usage(
        time_period: { start: start_date, end: end_date },
        granularity: granularity,
        metrics: [ "UnblendedCost" ],
        group_by: [ { type: "DIMENSION", key: "SERVICE" } ]
      )

      costs = []
      response.results_by_time.each do |period|
        period.groups.each do |group|
          service_code = group.keys.first
          next unless service_code.is_a?(String) && !service_code.strip.empty?

          amount = group.metrics["UnblendedCost"]&.amount
          next if amount.nil?

          costs << {
            period_start: period.time_period.start,
            period_end: Date.iso8601(period.time_period.end).prev_day.iso8601,
            granularity: granularity,
            service_code: service_code,
            amount: amount.to_s,
            currency: group.metrics["UnblendedCost"].unit || "USD"
          }
        end
      end
      { costs: costs, errors: [] }
    rescue *CREDENTIAL_ERRORS
      cost_failure("credentials_unavailable", "AWS credentials are unavailable. Sign in again and check your AWS profile.")
    rescue Aws::Errors::ServiceError => error
      if error.class.name.include?("DataUnavailableException") || error.class.name.include?("BillExpirationException")
        return cost_failure("cost_unavailable", "Cost Explorer data is not yet available for this AWS account. Enable Cost Explorer in AWS Billing or retry later.")
      end

      if access_denied_error?(error)
        return cost_failure(
          "cost_access_denied",
          "AWS denied read access to Cost Explorer. Activate IAM user and role access to Billing information in AWS Billing Account Settings (required even with ReadOnlyAccess), open Cost Explorer once to enable it, and ensure ce:GetCostAndUsage is allowed."
        )
      end

      cost_failure("aws_api_error", safe_api_message(error, fallback: "AWS could not complete cost discovery. Check permissions, then retry."))
    rescue Seahorse::Client::NetworkingError
      cost_failure("network_error", "AWS could not be reached. Check your connection and retry.")
    rescue ArgumentError, Date::Error
      cost_failure("invalid_context", "Provide provider aws, ISO dates, and DAILY or MONTHLY granularity.")
    end

    def self.permission_denied_message?(message)
      message.to_s.include?("denied read access")
    end

    private

    def build_aws_client(klass, region:, credentials:)
      options = { region: region, retry_limit: 2, http_open_timeout: 5, http_read_timeout: 15 }
      options[:credentials] = credentials if credentials
      klass.new(options)
    end

    def call_regional_factory(factory, region, credentials)
      return factory.call(region) if factory.arity == 1

      factory.call(region, credentials)
    end

    def call_cost_factory(credentials)
      return @cost_explorer_client_factory.call if @cost_explorer_client_factory.arity == 0

      @cost_explorer_client_factory.call(credentials)
    end

    def fetch_context_value(hash, key)
      hash.key?(key) ? hash[key] : hash[key.to_s]
    end

    def resolve_regions(connection_context)
      raw_regions = fetch_context_value(connection_context, :regions)
      if raw_regions
        return nil unless raw_regions.is_a?(Array) && raw_regions.any? &&
          raw_regions.all? { |value| valid_region?(value) }

        return raw_regions.uniq
      end

      region = fetch_context_value(connection_context, :region)
      return nil unless valid_region?(region)

      [ region ]
    end

    def valid_region?(value)
      value.is_a?(String) && value.match?(/\A[a-z]{2}(?:-[a-z]+)+-\d+\z/)
    end

    def list_account_wide_resources(types, regions, credentials, result)
      result[:verified_regions] ||= {}
      regional_types = types.reject { |type| type == "s3" }
      regional_results = run_regional_discovery(regional_types, regions, credentials)
      merge_regional_results(regional_results, result)

      discover_account_wide_s3(regions, regional_results, credentials, result) if types.include?("s3")
    end

    def run_regional_discovery(regional_types, regions, credentials)
      regional_tasks = regional_types.product(regions)
      return [] if regional_tasks.empty?

      run_bounded_tasks(regional_tasks, max_threads: 6) do |(type, region)|
        service_result = discover(type, region, credentials: credentials, filter_s3_region: false)
        {
          type: type,
          region: region,
          resources: service_result[:resources],
          errors: service_result[:errors].map { |err| err.merge(region: region) }
        }
      end
    end

    def merge_regional_results(regional_results, result)
      regional_results.group_by { |entry| entry[:type] }.each do |type, entries|
        entries.each { |entry| result[:resources].concat(entry[:resources]) }

        succeeded_regions = entries.select { |entry| entry[:errors].empty? }.map { |entry| entry[:region] }
        result[:verified_regions][type] = succeeded_regions

        succeeded_any = succeeded_regions.any?
        all_errors = entries.flat_map { |entry| entry[:errors] }
        # When an IAM role succeeds in at least one region, region-scoped SCP denials elsewhere are expected.
        kept_errors = if succeeded_any
          all_errors.reject { |err| self.class.permission_denied_message?(err[:message]) }
        elsif all_errors.any? && all_errors.all? { |err| self.class.permission_denied_message?(err[:message]) }
          [ all_errors.first.except(:region) ]
        else
          all_errors
        end
        result[:errors].concat(kept_errors)
      end
    end

    def discover_account_wide_s3(regions, regional_results, credentials, result)
      accessible_regions = regional_results.select { |entry| %w[ec2 rds].include?(entry[:type]) && entry[:errors].empty? }
        .map { |entry| entry[:region] }
      preferred = [ ENV["AWS_REGION"].to_s.strip, "us-east-1", "us-east-2" ].select { |region| !region.empty? && regions.include?(region) }
      candidates = (accessible_regions + preferred + regions).uniq

      last_error_result = nil
      candidates.each do |candidate_region|
        service_result = discover("s3", candidate_region, credentials: credentials, filter_s3_region: false)
        if service_result[:errors].empty?
          result[:verified_regions]["s3"] = [ candidate_region ]
          result[:resources].concat(service_result[:resources])
          return
        end

        last_error_result = service_result
        break unless service_result[:errors].all? { |err| self.class.permission_denied_message?(err[:message]) }
      end

      result[:verified_regions]["s3"] = []
      result[:errors].concat(last_error_result[:errors]) if last_error_result
    end

    def run_bounded_tasks(items, max_threads:)
      return items.map { |item| yield item } if items.size <= 1

      queue = Queue.new
      items.each_with_index { |item, index| queue << [ index, item ] }
      outputs = Array.new(items.size)
      worker_count = [ max_threads, items.size ].min

      threads = Array.new(worker_count) do
        Thread.new do
          loop do
            pair = queue.pop(true)
            index, item = pair
            outputs[index] = yield item
          end
        rescue ThreadError
          nil
        end
      end
      threads.each(&:join)
      outputs
    end

    def discover(type, region, credentials: nil, filter_s3_region: true)
      case type
      when "ec2" then list_ec2(region, credentials)
      when "s3" then list_s3(region, credentials, filter_region: filter_s3_region)
      when "rds" then list_rds(region, credentials)
      when "bedrock" then list_bedrock(region, credentials)
      else failure(type, "unsupported_resource_type", "This resource type is not supported.")
      end
    rescue InvalidResource
      failure(type, "invalid_resource", "AWS returned incomplete or inconsistent resource identity or region data. Retry discovery.")
    rescue *CREDENTIAL_ERRORS
      failure(type, "credentials_unavailable", "AWS credentials are unavailable. Sign in again and check your AWS profile.")
    rescue Aws::Errors::ServiceError => error
      # Never expose SDK messages: they may contain account details or request data.
      failure(type, "aws_api_error", safe_api_message(error, fallback: "AWS could not complete discovery. Check your session and read-only permissions, then retry."))
    rescue Seahorse::Client::NetworkingError
      failure(type, "network_error", "AWS could not be reached. Check your connection and retry.")
    end

    def safe_api_message(error, fallback:)
      if access_denied_error?(error)
        return "AWS denied read access for this service. Check IAM role permissions and retry."
      end

      fallback
    end

    def access_denied_error?(error)
      ACCESS_DENIED_PATTERNS.any? { |pattern| error.class.name.include?(pattern) || error.code.to_s.include?(pattern) }
    end

    def list_ec2(region, credentials)
      client = call_regional_factory(@ec2_client_factory, region, credentials)
      cloudwatch = call_regional_factory(@cloudwatch_client_factory, region, credentials)
      instances = []
      client.describe_instances(max_results: 1000).each_page do |page|
        page.reservations.each do |reservation|
          reservation.instances.each do |instance|
            raise InvalidResource unless instance.instance_id.is_a?(String) && !instance.instance_id.strip.empty?

            instances << instance
          end
        end
      end

      cpu_by_id = ec2_cpu_averages(cloudwatch, instances.map(&:instance_id))
      resources = instances.map { |instance| normalize_instance(instance, region, cpu_by_id[instance.instance_id]) }
      { resources: resources, errors: [] }
    end

    def list_s3(region, credentials, filter_region:)
      client = call_regional_factory(@s3_client_factory, region, credentials)
      cloudwatch = call_regional_factory(@cloudwatch_client_factory, region, credentials)
      buckets = []
      list_options = { max_buckets: 1000 }
      list_options[:bucket_region] = region if filter_region

      client.list_buckets(list_options).each_page do |page|
        page.buckets.each do |bucket|
          bucket_region = bucket.bucket_region
          valid = bucket.name.is_a?(String) && !bucket.name.strip.empty? && valid_region?(bucket_region)
          valid &&= (bucket_region == region) if filter_region
          raise InvalidResource unless valid

          buckets << bucket
        end
      end

      stats_by_region = buckets.group_by(&:bucket_region).transform_values do |region_buckets|
        target_cw = region_buckets.first.bucket_region == region ? cloudwatch :
          call_regional_factory(@cloudwatch_client_factory, region_buckets.first.bucket_region, credentials)
        s3_cloudwatch_stats_batch(target_cw, region_buckets.map(&:name))
      end

      resources = buckets.map do |bucket|
        bucket_region = bucket.bucket_region
        encoded_name = URI.encode_www_form_component(bucket.name)
        creation = bucket.creation_date&.utc&.iso8601
        size_bytes, object_count = stats_by_region.dig(bucket_region, bucket.name) || [ nil, nil ]
        {
          provider: "aws",
          resource_id: bucket.name,
          service: "s3",
          name: bucket.name,
          region: bucket_region,
          metadata: {
            creation_date: creation,
            size_bytes: size_bytes,
            object_count: object_count
          },
          console_url: Aws::Partitions.partition("aws").region?(bucket_region) ?
            "https://s3.console.aws.amazon.com/s3/buckets/#{encoded_name}?region=#{bucket_region}&tab=objects" : nil
        }
      end
      { resources: resources, errors: [] }
    end

    def list_rds(region, credentials)
      client = call_regional_factory(@rds_client_factory, region, credentials)
      resources = []
      client.describe_db_instances(max_records: 100).each_page do |page|
        page.db_instances.each { |instance| resources << normalize_db_instance(instance, region) }
      end
      { resources: resources, errors: [] }
    end

    def list_bedrock(region, credentials)
      client = call_regional_factory(@bedrock_client_factory, region, credentials)
      cloudwatch = call_regional_factory(@cloudwatch_client_factory, region, credentials)
      resources = []
      seen_ids = {}

      # 1. Account-owned custom models and provisioned throughputs.
      each_optional_bedrock_page(client, :list_custom_models) do |page|
        Array(page.model_summaries).each do |model|
          record = normalize_custom_bedrock_model(model, region)
          seen_ids[record[:resource_id]] = true
          resources << record
        end
      end

      each_optional_bedrock_page(client, :list_provisioned_model_throughputs) do |page|
        Array(page.provisioned_model_summaries).each do |summary|
          record = normalize_provisioned_bedrock_model(summary, region)
          seen_ids[record[:resource_id]] = true
          resources << record
        end
      end

      # 2. On-demand foundation models that have observed Bedrock CloudWatch invocations.
      invoked_ids = invoked_bedrock_model_ids(cloudwatch)
      if invoked_ids.any?
        client.list_foundation_models.model_summaries.each do |model|
          next unless invoked_ids.include?(model.model_id) && !seen_ids[model.model_id]

          seen_ids[model.model_id] = true
          resources << normalize_bedrock_model(model, region)
        end
      end

      { resources: resources, errors: [] }
    end

    def each_optional_bedrock_page(client, operation)
      return unless client.respond_to?(operation)

      client.public_send(operation).each_page { |page| yield page }
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError
      nil
    end

    def invoked_bedrock_model_ids(cloudwatch)
      model_ids = []
      cloudwatch.list_metrics(namespace: "AWS/Bedrock", metric_name: "Invocations").each_page do |page|
        page.metrics.each do |metric|
          dim = metric.dimensions.find { |entry| entry.name == "ModelId" }
          model_ids << dim.value if dim && dim.value.is_a?(String) && !dim.value.strip.empty?
        end
      end
      model_ids.uniq
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError
      []
    end

    def normalize_instance(instance, region, cpu_utilization_pct)
      name = instance.tags.find { |tag| tag.key == "Name" }&.value
      name = instance.instance_id if name.nil? || name.strip.empty?
      instance_id = URI.encode_www_form_component(instance.instance_id)
      instance_type = instance.instance_type

      {
        provider: "aws",
        resource_id: instance.instance_id,
        service: "ec2",
        name: name,
        region: region,
        metadata: {
          instance_type: instance_type,
          state: instance.state&.name,
          cpu_utilization_pct: cpu_utilization_pct,
          estimated_monthly_cost_usd: EC2_MONTHLY_USD[instance_type]
        },
        console_url: console_url(region, "ec2", instance_id)
      }
    end

    def normalize_db_instance(instance, region)
      resource_id = instance.db_instance_identifier
      raise InvalidResource unless resource_id.is_a?(String) && !resource_id.strip.empty?

      storage = instance.allocated_storage
      multi_az = instance.multi_az.nil? ? nil : instance.multi_az.to_s
      instance_class = instance.db_instance_class

      {
        provider: "aws",
        resource_id: resource_id,
        service: "rds",
        name: resource_id,
        region: region,
        metadata: {
          engine: instance.engine,
          engine_version: instance.engine_version,
          instance_class: instance_class,
          status: instance.db_instance_status,
          multi_az: multi_az,
          storage_gb: storage.nil? ? nil : storage.to_s,
          estimated_monthly_cost_usd: RDS_MONTHLY_USD[instance_class]
        },
        console_url: console_url(region, "rds", URI.encode_www_form_component(resource_id))
      }
    end

    def normalize_bedrock_model(model, region)
      model_id = model.model_id
      raise InvalidResource unless model_id.is_a?(String) && !model_id.strip.empty?

      modalities = Array(model.input_modalities).map(&:to_s).join(",")
      modalities = nil if modalities.empty?
      lifecycle = model.model_lifecycle&.status&.to_s

      {
        provider: "aws",
        resource_id: model_id,
        service: "bedrock",
        name: nonblank_or_fallback(model.model_name, model_id),
        region: region,
        metadata: {
          provider_name: model.provider_name,
          lifecycle_status: lifecycle,
          input_modalities: modalities,
          estimated_monthly_cost_usd: nil
        },
        console_url: bedrock_console_url(region)
      }
    end

    def normalize_custom_bedrock_model(model, region)
      arn = model.model_arn.to_s
      raise InvalidResource if arn.strip.empty?

      {
        provider: "aws",
        resource_id: arn,
        service: "bedrock",
        name: nonblank_or_fallback(model.model_name, arn),
        region: region,
        metadata: {
          provider_name: "Custom",
          lifecycle_status: "ACTIVE",
          input_modalities: nil,
          estimated_monthly_cost_usd: nil
        },
        console_url: bedrock_console_url(region)
      }
    end

    def normalize_provisioned_bedrock_model(summary, region)
      arn = summary.provisioned_model_arn.to_s
      raise InvalidResource if arn.strip.empty?

      status_str = summary.status.to_s
      {
        provider: "aws",
        resource_id: arn,
        service: "bedrock",
        name: nonblank_or_fallback(summary.provisioned_model_name, arn),
        region: region,
        metadata: {
          provider_name: "Provisioned",
          lifecycle_status: status_str.strip.empty? ? nil : status_str,
          input_modalities: nil,
          estimated_monthly_cost_usd: nil
        },
        console_url: bedrock_console_url(region)
      }
    end

    def nonblank_or_fallback(value, fallback)
      text = value.to_s
      text.strip.empty? ? fallback : text
    end

    def bedrock_console_url(region)
      return unless Aws::Partitions.partition("aws").region?(region)

      "https://#{region}.console.aws.amazon.com/bedrock/home?region=#{region}#/models"
    end

    def ec2_cpu_averages(cloudwatch, instance_ids)
      return {} if instance_ids.empty?

      queries = instance_ids.each_with_index.map do |instance_id, index|
        {
          id: "ec2_#{index}",
          metric_stat: {
            metric: {
              namespace: "AWS/EC2",
              metric_name: "CPUUtilization",
              dimensions: [ { name: "InstanceId", value: instance_id } ]
            },
            period: 24 * 60 * 60,
            stat: "Average"
          }
        }
      end

      values_by_query = fetch_cloudwatch_metric_data(cloudwatch, queries, period_days: 1)
      instance_ids.each_with_index.to_h do |instance_id, index|
        raw = values_by_query["ec2_#{index}"]
        [ instance_id, raw ? format("%.2f", raw) : nil ]
      end
    end

    def s3_cloudwatch_stats_batch(cloudwatch, bucket_names)
      return {} if bucket_names.empty?

      queries = []
      bucket_names.each_with_index do |bucket_name, index|
        queries << {
          id: "size_#{index}",
          metric_stat: {
            metric: {
              namespace: "AWS/S3",
              metric_name: "BucketSizeBytes",
              dimensions: [
                { name: "BucketName", value: bucket_name },
                { name: "StorageType", value: "StandardStorage" }
              ]
            },
            period: 3 * 24 * 60 * 60,
            stat: "Average"
          }
        }
        queries << {
          id: "count_#{index}",
          metric_stat: {
            metric: {
              namespace: "AWS/S3",
              metric_name: "NumberOfObjects",
              dimensions: [
                { name: "BucketName", value: bucket_name },
                { name: "StorageType", value: "AllStorageTypes" }
              ]
            },
            period: 3 * 24 * 60 * 60,
            stat: "Average"
          }
        }
      end

      values_by_query = fetch_cloudwatch_metric_data(cloudwatch, queries, period_days: 3)
      bucket_names.each_with_index.to_h do |bucket_name, index|
        size = values_by_query["size_#{index}"]
        count = values_by_query["count_#{index}"]
        [ bucket_name, [ size && size.to_i.to_s, count && count.to_i.to_s ] ]
      end
    end

    def fetch_cloudwatch_metric_data(cloudwatch, queries, period_days:)
      end_time = Time.now.utc
      start_time = end_time - period_days * 24 * 60 * 60
      values = {}

      queries.each_slice(500) do |batch|
        cloudwatch.get_metric_data(
          metric_data_queries: batch,
          start_time: start_time,
          end_time: end_time,
          scan_by: "TimestampDescending"
        ).each_page do |page|
          page.metric_data_results.each do |entry|
            next if values.key?(entry.id) || entry.values.nil? || entry.values.empty?

            values[entry.id] = entry.values.first
          end
        end
      end

      values
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError
      {}
    end

    def console_url(region, service, encoded_id)
      return unless Aws::Partitions.partition("aws").region?(region)

      case service
      when "ec2"
        "https://#{region}.console.aws.amazon.com/ec2/home?region=#{region}#InstanceDetails:instanceId=#{encoded_id}"
      when "rds"
        "https://#{region}.console.aws.amazon.com/rds/home?region=#{region}#database:id=#{encoded_id};is-cluster=false"
      end
    end

    def failure(type, code, message)
      { resources: [], errors: [ { resource_type: type, code: code, message: message } ] }
    end

    def cost_failure(code, message)
      { costs: [], errors: [ { resource_type: "cost", code: code, message: message } ] }
    end
  end
end
