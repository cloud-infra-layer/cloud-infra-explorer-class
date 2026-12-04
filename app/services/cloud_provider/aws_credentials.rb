require "aws-sdk-core"
require "aws-sdk-ec2"

module CloudProvider
  class AwsCredentials
    DEFAULT_FALLBACK_REGIONS = %w[us-east-1 us-east-2 us-west-1 us-west-2].freeze

    SAFE_MESSAGES = {
      "credentials_unavailable" => "Host AWS credentials are unavailable to assume the target IAM role.",
      "access_denied" => "AWS denied assuming the IAM role. Check the role trust policy, ExternalId, and Role ARN.",
      "invalid_role_arn" => "Provide a valid AWS IAM Role ARN and ExternalId.",
      "network_error" => "AWS STS could not be reached. Check connectivity and retry."
    }.freeze

    def initialize(
      sts_client_factory: ->(region) {
        Aws::STS::Client.new(region: region, retry_limit: 2, http_open_timeout: 5, http_read_timeout: 15)
      },
      sts_identity_client_factory: ->(region, credentials) {
        Aws::STS::Client.new(region: region, credentials: credentials, retry_limit: 2, http_open_timeout: 5, http_read_timeout: 15)
      },
      ec2_regions_client_factory: ->(region, credentials) {
        Aws::EC2::Client.new(region: region, credentials: credentials, retry_limit: 2, http_open_timeout: 5, http_read_timeout: 15)
      }
    )
      @sts_client_factory = sts_client_factory
      @sts_identity_client_factory = sts_identity_client_factory
      @ec2_regions_client_factory = ec2_regions_client_factory
    end

    def for_environment(environment, region: nil)
      return nil unless environment&.connected_role?

      sts_region = resolve_sts_region(region)
      assume_role_credentials(
        role_arn: environment.role_arn,
        external_id: resolved_external_id(role_arn: environment.role_arn, external_id: environment.external_id),
        session_name: "cloud-infra-explorer-#{environment.id || 'env'}",
        region: sts_region
      )
    end

    def verify(role_arn:, external_id:, region: "us-east-1")
      cleaned_arn = role_arn.to_s.strip
      effective_external_id = resolved_external_id(role_arn: cleaned_arn, external_id: external_id).to_s.strip
      unless cleaned_arn.match?(Environment::ROLE_ARN_FORMAT) && !effective_external_id.empty?
        return failure("invalid_role_arn")
      end

      credentials = assume_role_credentials(
        role_arn: cleaned_arn,
        external_id: effective_external_id,
        session_name: "cloud-infra-explorer-verify",
        region: region
      )
      identity = @sts_identity_client_factory.call(region, credentials).get_caller_identity
      regions = discover_enabled_regions(credentials: credentials, region: region)
      { ok: true, aws_account_id: identity.account, enabled_regions: regions }
    rescue *CloudProvider::Adapter::CREDENTIAL_ERRORS
      failure("credentials_unavailable")
    rescue Aws::Errors::ServiceError
      failure("access_denied")
    rescue Seahorse::Client::NetworkingError
      failure("network_error")
    end

    def discover_enabled_regions(credentials:, region: "us-east-1")
      return DEFAULT_FALLBACK_REGIONS unless credentials

      response = @ec2_regions_client_factory.call(region, credentials).describe_regions(all_regions: false)
      regions = Array(response.regions).filter_map { |entry| entry.region_name.to_s.strip if entry.region_name }.reject(&:empty?).uniq.sort
      regions.empty? ? DEFAULT_FALLBACK_REGIONS : regions
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError
      DEFAULT_FALLBACK_REGIONS
    end

    private

    def resolved_external_id(role_arn:, external_id:)
      sandbox_arn = ENV["SANDBOX_DEMO_ROLE_ARN"].to_s.strip
      sandbox_ext = ENV["SANDBOX_DEMO_EXTERNAL_ID"].to_s.strip
      if !sandbox_arn.empty? && !sandbox_ext.empty? && role_arn.to_s.strip == sandbox_arn
        return sandbox_ext
      end

      external_id
    end

    def resolve_sts_region(region)
      explicit = region.to_s.strip
      return explicit unless explicit.empty?

      env_region = ENV["AWS_REGION"].to_s.strip
      env_region.empty? ? "us-east-1" : env_region
    end

    def assume_role_credentials(role_arn:, external_id:, session_name:, region:)
      Aws::AssumeRoleCredentials.new(
        client: @sts_client_factory.call(region),
        role_arn: role_arn,
        external_id: external_id,
        role_session_name: session_name,
        duration_seconds: 3600
      )
    end

    def failure(code)
      { ok: false, code: code, message: SAFE_MESSAGES.fetch(code) }
    end
  end
end
