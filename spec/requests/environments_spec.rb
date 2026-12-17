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
    expect(doc.at_css("h2.health-panel-title")&.text).to eq("Cloud Accounts")
    disconnect_button = doc.at_css("button.cost-chart-range--danger")
    expect(disconnect_button&.text).to eq("Disconnect")
    disconnect_form = disconnect_button&.ancestors("form")&.first
    expect(disconnect_form["data-controller"]).to eq("confirm")
    expect(disconnect_form["data-action"]).to eq("submit->confirm#submit")
    expect(disconnect_form["data-confirm-message-value"]).to include("Live Account")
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

  it "ignores submitted external_id params and enforces the workspace external_id" do
    role_arn = "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    expect(verifier).to receive(:verify).with(
      role_arn: role_arn,
      external_id: workspace.external_id,
      region: "us-east-1"
    ).and_return(ok: true, aws_account_id: "821058455060", enabled_regions: %w[us-east-2])

    post environments_path, params: {
      environment: {
        name: "Spoof attempt",
        role_arn: role_arn,
        external_id: "attacker-supplied-external-id"
      }
    }

    created = workspace.environments.live.sole
    expect(created.external_id).to eq(workspace.external_id)
  end

  it "skips STS re-verification on label-only edits" do
    existing = workspace.environments.create!(
      name: "Account A", provider: "aws", region: "us-east-2", demo: false,
      role_arn: "arn:aws:iam::111111111111:role/RoleA",
      external_id: workspace.external_id, aws_account_id: "111111111111", enabled_regions: %w[us-east-2]
    )

    expect(verifier).not_to receive(:verify)
    patch environment_path(existing), params: { environment: { name: "Account A Renamed", role_arn: existing.role_arn } }
    expect(response).to redirect_to(environments_path)
    expect(existing.reload.name).to eq("Account A Renamed")
  end

  it "re-verifies role_arn changes on edit, blocks cross-account swaps, and allows same-account role rotation" do
    existing = workspace.environments.create!(
      name: "Account A", provider: "aws", region: "us-east-2", demo: false,
      role_arn: "arn:aws:iam::111111111111:role/RoleA",
      external_id: workspace.external_id, aws_account_id: "111111111111", enabled_regions: %w[us-east-2]
    )

    expect(verifier).to receive(:verify).with(
      role_arn: "arn:aws:iam::222222222222:role/RoleB",
      external_id: workspace.external_id,
      region: "us-east-1"
    ).and_return(ok: true, aws_account_id: "222222222222", enabled_regions: %w[us-east-1])

    patch environment_path(existing), params: {
      environment: {
        name: "Swapped Account",
        role_arn: "arn:aws:iam::222222222222:role/RoleB",
        external_id: "tampered-id"
      }
    }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include("differs from 111111111111")
    expect(existing.reload).to have_attributes(aws_account_id: "111111111111", role_arn: "arn:aws:iam::111111111111:role/RoleA")

    expect(verifier).to receive(:verify).with(
      role_arn: "arn:aws:iam::111111111111:role/RoleARotated",
      external_id: workspace.external_id,
      region: "us-east-1"
    ).and_return(ok: true, aws_account_id: "111111111111", enabled_regions: %w[us-east-1 us-east-2])

    patch environment_path(existing), params: {
      environment: { name: "Account A Renamed", role_arn: "arn:aws:iam::111111111111:role/RoleARotated" }
    }
    expect(response).to redirect_to(environments_path)
    expect(existing.reload).to have_attributes(
      role_arn: "arn:aws:iam::111111111111:role/RoleARotated",
      external_id: workspace.external_id,
      enabled_regions: %w[us-east-1 us-east-2]
    )
  end

  it "displays SANDBOX_DEMO_ROLE_ARN hint on /environments/new without exposing SANDBOX_DEMO_EXTERNAL_ID" do
    sandbox_arn = "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    prev_arn = ENV["SANDBOX_DEMO_ROLE_ARN"]
    prev_ext = ENV["SANDBOX_DEMO_EXTERNAL_ID"]
    ENV["SANDBOX_DEMO_ROLE_ARN"] = sandbox_arn
    ENV["SANDBOX_DEMO_EXTERNAL_ID"] = "hidden-sandbox-external-id"

    get new_environment_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Read-Only IAM Role Setup", sandbox_arn, "IAM user and role access to Billing information", "Cost Explorer")
    expect(response.body).not_to include("hidden-sandbox-external-id", "create an IAM user", "access keys")
  ensure
    prev_arn.nil? ? ENV.delete("SANDBOX_DEMO_ROLE_ARN") : ENV["SANDBOX_DEMO_ROLE_ARN"] = prev_arn
    prev_ext.nil? ? ENV.delete("SANDBOX_DEMO_EXTERNAL_ID") : ENV["SANDBOX_DEMO_EXTERNAL_ID"] = prev_ext
  end
end
