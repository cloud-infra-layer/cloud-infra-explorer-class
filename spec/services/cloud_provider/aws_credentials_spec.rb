require "spec_helper"
require_relative "../../../app/services/cloud_provider/adapter"
require_relative "../../../app/services/cloud_provider/aws_credentials"

RSpec.describe CloudProvider::AwsCredentials do
  let(:sts_client) { Aws::STS::Client.new(region: "us-east-1", stub_responses: true) }
  let(:identity_client) { Aws::STS::Client.new(region: "us-east-1", stub_responses: true) }
  let(:ec2_client) { Aws::EC2::Client.new(region: "us-east-1", stub_responses: true) }
  let(:resolver) do
    described_class.new(
      sts_client_factory: ->(_region) { sts_client },
      sts_identity_client_factory: ->(_region, _creds) { identity_client },
      ec2_regions_client_factory: ->(_region, _creds) { ec2_client }
    )
  end

  it "verifies a valid cross-account IAM Role ARN and returns account ID and enabled regions" do
    sts_client.stub_responses(:assume_role, {
      credentials: {
        access_key_id: "ASIAEXAMPLE",
        secret_access_key: "secret",
        session_token: "token",
        expiration: Time.now + 3600
      }
    })
    identity_client.stub_responses(:get_caller_identity, account: "821058455060", arn: "arn:aws:sts::821058455060:assumed-role/CloudExplorerReadOnly/verify")
    ec2_client.stub_responses(:describe_regions, regions: [ { region_name: "us-east-2" }, { region_name: "us-east-1" } ])

    result = resolver.verify(
      role_arn: "arn:aws:iam::821058455060:role/CloudExplorerReadOnly",
      external_id: "ext-123"
    )
    expect(result).to eq(ok: true, aws_account_id: "821058455060", enabled_regions: %w[us-east-1 us-east-2])
  end

  it "rejects malformed Role ARNs before calling STS" do
    expect(sts_client).not_to receive(:assume_role)
    result = resolver.verify(role_arn: "not-an-arn", external_id: "ext-123")
    expect(result).to include(ok: false, code: "invalid_role_arn")
  end

  it "sanitizes STS access denied errors" do
    sts_client.stub_responses(:assume_role, Aws::STS::Errors::AccessDenied.new(nil, "secret-arn-leak"))
    result = resolver.verify(
      role_arn: "arn:aws:iam::821058455060:role/CloudExplorerReadOnly",
      external_id: "ext-123"
    )
    expect(result).to include(ok: false, code: "access_denied")
    expect(result[:message]).not_to include("secret-arn-leak")
  end

  it "uses host STS control region instead of alphabetically sorted environment scan regions" do
    observed_regions = []
    custom_resolver = described_class.new(
      sts_client_factory: ->(region) {
        observed_regions << region
        sts_client
      }
    )
    sts_client.stub_responses(:assume_role, {
      credentials: {
        access_key_id: "ASIAEXAMPLE",
        secret_access_key: "secret",
        session_token: "token",
        expiration: Time.now + 3600
      }
    })
    environment = Struct.new(:id, :role_arn, :external_id, :connected_role?, :scan_regions).new(
      7,
      "arn:aws:iam::821058455060:role/CloudExplorerReadOnly",
      "ext-123",
      true,
      %w[ap-northeast-1 us-east-1 us-east-2]
    )

    creds = custom_resolver.for_environment(environment)
    expect(creds).to be_a(Aws::AssumeRoleCredentials)
    expect(observed_regions).to eq([ "us-east-1" ])
  end

  it "substitutes SANDBOX_DEMO_EXTERNAL_ID only for exact SANDBOX_DEMO_ROLE_ARN matches" do
    sandbox_arn = "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    customer_arn = "arn:aws:iam::111111111111:role/CustomerReadOnly"
    prev_arn = ENV["SANDBOX_DEMO_ROLE_ARN"]
    prev_ext = ENV["SANDBOX_DEMO_EXTERNAL_ID"]
    ENV["SANDBOX_DEMO_ROLE_ARN"] = sandbox_arn
    ENV["SANDBOX_DEMO_EXTERNAL_ID"] = "secret-sandbox-external-id"

    observed_external_ids = []
    sts_client.stub_responses(:assume_role, ->(context) {
      observed_external_ids << context.params[:external_id]
      {
        credentials: {
          access_key_id: "ASIAEXAMPLE",
          secret_access_key: "secret",
          session_token: "token",
          expiration: Time.now + 3600
        }
      }
    })
    identity_client.stub_responses(:get_caller_identity, account: "821058455060", arn: "arn:aws:sts::821058455060:assumed-role/CloudInfraExplorerReadOnly/verify")
    ec2_client.stub_responses(:describe_regions, regions: [ { region_name: "us-east-2" } ])

    expect(resolver.verify(role_arn: sandbox_arn, external_id: "random-workspace-ext")).to include(ok: true)
    expect(resolver.verify(role_arn: customer_arn, external_id: "random-workspace-ext")).to include(ok: true)

    env = Struct.new(:id, :role_arn, :external_id, :connected_role?, :scan_regions).new(
      9, sandbox_arn, "random-workspace-ext", true, %w[us-east-2]
    )
    resolver.for_environment(env)

    expect(observed_external_ids).to eq([
      "secret-sandbox-external-id",
      "random-workspace-ext",
      "secret-sandbox-external-id"
    ])
  ensure
    prev_arn.nil? ? ENV.delete("SANDBOX_DEMO_ROLE_ARN") : ENV["SANDBOX_DEMO_ROLE_ARN"] = prev_arn
    prev_ext.nil? ? ENV.delete("SANDBOX_DEMO_EXTERNAL_ID") : ENV["SANDBOX_DEMO_EXTERNAL_ID"] = prev_ext
  end
end
