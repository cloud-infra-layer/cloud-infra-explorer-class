require "rails_helper"

RSpec.describe "Connected AWS accounts", type: :request do
  let!(:auth) { sign_in_via_oauth }
  let(:workspace) { auth.fetch(:workspace) }
  let(:verifier) { instance_double(CloudProvider::AwsCredentials) }

  before do
    allow(CloudProvider::AwsCredentials).to receive(:new).and_return(verifier)
  end

  it "verifies and connects a new AWS account, auto-detects enabled regions, and excludes demo mode afterward" do
    Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    expect(verifier).to receive(:verify).with(
      role_arn: "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly",
      external_id: workspace.external_id,
      region: "us-east-1"
    ).and_return(ok: true, aws_account_id: "821058455060", enabled_regions: %w[us-east-1 us-east-2])

    post environments_path, params: {
      environment: {
        name: "Team Sandbox",
        role_arn: "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
      }
    }

    created = workspace.environments.live.sole
    expect(created).to have_attributes(
      name: "Team Sandbox",
      aws_account_id: "821058455060",
      external_id: workspace.external_id,
      connection_status: "connected",
      enabled_regions: %w[us-east-1 us-east-2]
    )
    expect(response).to redirect_to(dashboard_path(environment_id: created.id))

    follow_redirect!
    expect(response.body).to include("Team Sandbox", "821058455060")
    expect(response.body).not_to include("Demo Mode", "DEMO ACCOUNT", "CONNECTED ACCOUNT")
  end

  it "reuses the workspace ExternalId when reconnecting the same Role ARN after disconnect" do
    role_arn = "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    allow(verifier).to receive(:verify).with(
      role_arn: role_arn,
      external_id: workspace.external_id,
      region: "us-east-1"
    ).and_return(ok: true, aws_account_id: "821058455060", enabled_regions: %w[us-east-1 us-east-2])

    post environments_path, params: { environment: { name: "First", role_arn: role_arn } }
    env = workspace.environments.live.sole
    delete environment_path(env)

    get new_environment_path
    expect(response.body).to include(workspace.external_id)

    post environments_path, params: { environment: { name: "Reconnected", role_arn: role_arn } }
    expect(workspace.environments.live.sole).to have_attributes(name: "Reconnected", external_id: workspace.external_id)
  end

  it "renders validation errors without saving when STS verification fails" do
    allow(verifier).to receive(:verify).and_return(ok: false, code: "access_denied", message: "AWS denied assuming the IAM role.")

    expect {
      post environments_path, params: {
        environment: {
          name: "Broken Account",
          role_arn: "arn:aws:iam::821058455060:role/Missing",
          external_id: "ext-abc"
        }
      }
    }.not_to change(Environment, :count)

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("AWS denied assuming the IAM role.")
  end

  it "renders AWS IAM Console setup instructions without Option A, em-dashes, or local sandbox notes" do
    previous = ENV["AWS_APP_PRINCIPAL_ARN"]
    ENV["AWS_APP_PRINCIPAL_ARN"] = "arn:aws:iam::821058455060:role/managed/AccountFullAccessRole"

    get new_environment_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Account ID", "Require external ID", "ec2:DescribeInstances", "ce:GetCostAndUsage")
    expect(response.body).not_to include("Option A", "Custom trust policy", "aws login", "cloud-explorer-source", "Services to scan", "region-checkbox", "—")
  ensure
    previous.nil? ? ENV.delete("AWS_APP_PRINCIPAL_ARN") : ENV["AWS_APP_PRINCIPAL_ARN"] = previous
  end

  it "renders /environments without Connected Accounts header, empty-state banner line, or Test Connection button" do
    get environments_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("No live cloud accounts are connected to", "Test Connection")
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("h1")).to be_empty
    expect(doc.css("a[href='#{new_environment_path}']").size).to eq(1)

    workspace = Workspace.last
    workspace.environments.create!(
      name: "Live Account", provider: "aws", region: "us-east-1", demo: false,
      role_arn: "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly",
      external_id: workspace.external_id, aws_account_id: "821058455060"
    )

    get environments_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Test Connection")
    doc = Nokogiri::HTML(response.body)
    disconnect_button = doc.at_css("button.cost-chart-range--danger")
    expect(disconnect_button&.text).to eq("Disconnect")
  end

  it "isolates environments across workspaces" do
    other_workspace = Workspace.create!(name: "Other team")
    other_env = other_workspace.environments.create!(name: "Secret Account", provider: "aws", region: "us-east-1")

    get edit_environment_path(other_env)
    expect(response).to have_http_status(:not_found)

    delete environment_path(other_env)
    expect(response).to have_http_status(:not_found)
    expect(other_env.reload).to be_persisted
  end
end
