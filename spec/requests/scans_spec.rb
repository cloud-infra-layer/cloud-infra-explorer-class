require "rails_helper"

RSpec.describe "Manual scans", type: :request do
  let!(:auth) { sign_in_via_oauth }
  let(:workspace) { auth.fetch(:workspace) }
  let!(:environment) { workspace.environments.create!(name: "Scan request specs", provider: "aws", region: "us-east-2") }
  let(:path) { environment_scans_path(environment) }
  let(:record) do
    { provider: "aws", service: "ec2", resource_id: "i-request-scan", name: "Request server",
      region: environment.region, metadata: { state: "running" }, console_url: nil }
  end
  let(:result) { { resources: [ record ], errors: [] } }
  let(:costs_result) { { costs: [], errors: [] } }
  let(:adapter) { instance_double(CloudProvider::Adapter, list_resources: result, list_costs: costs_result) }

  around do |example|
    original = ENV["ENABLE_MANUAL_SCANS"]
    ENV["ENABLE_MANUAL_SCANS"] = "true"
    example.run
  ensure
    original.nil? ? ENV.delete("ENABLE_MANUAL_SCANS") : ENV["ENABLE_MANUAL_SCANS"] = original
  end

  before do
    allow(CloudProvider::Adapter).to receive(:new).and_return(adapter)
  end

  it "disables scans when ENABLE_MANUAL_SCANS is missing" do
    ENV.delete("ENABLE_MANUAL_SCANS")
    expect(adapter).not_to receive(:list_resources)
    post path
    expect(response).to have_http_status(:not_found)
    expect(environment.scans).to be_empty
  end

  [ [], [ "lambda" ], [ "ec2", "ec2" ], "ec2", { service: "ec2" } ].each do |types|
    it "rejects invalid resource types #{types.inspect} before discovery" do
      expect(adapter).not_to receive(:list_resources)
      post path, params: { resource_types: types }, as: :json
      expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
      expect(flash[:alert]).to eq("Select valid inventory resource types.")
      expect(environment.scans).to be_empty
    end
  end

  it "enqueues an async scan job and completes inventory and cost sync" do
    expect(adapter).to receive(:list_resources).with({
      provider: "aws",
      regions: [ environment.region ],
      resource_types: Resource::SERVICES,
      account_wide: true
    }).and_return(result)
    expect(adapter).to receive(:list_costs).and_return(costs_result)

    perform_enqueued_jobs do
      post path
    end

    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(environment.scans.sole).to have_attributes(status: "completed", created_count: 1, discovered_count: 1)
    expect(environment.resources.sole.name).to eq("Request server")
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css(".scan-popup[role=status]").text).to include("Scan completed: 1 created · 0 updated.")
  end

  it "prevents overlapping running scans for the same environment" do
    environment.scans.create!(resource_types: %w[ec2], status: "running", started_at: Time.current)

    expect { post path }.not_to change { environment.scans.count }
    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(flash[:alert]).to include("already in progress")

    # Simulate an uncached unique constraint race even when validations are bypassed.
    relation = instance_double(ActiveRecord::Associations::CollectionProxy)
    allow_any_instance_of(Environment).to receive(:scans).and_return(relation)
    allow(relation).to receive(:create!).and_raise(ActiveRecord::RecordNotUnique, "duplicate key")
    expect(EnvironmentScanJob).not_to receive(:perform_later)

    post path
    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(flash[:alert]).to include("already in progress")
  end

  [ %w[ec2], %w[s3], %w[ec2 s3] ].each do |types|
    it "passes the requested selection #{types.join(' and ')} to discovery and shows a transient popup" do
      expect(adapter).to receive(:list_resources).with({
        provider: "aws",
        regions: [ environment.region ],
        resource_types: types,
        account_wide: true
      }).and_return(resources: [], errors: [])

      perform_enqueued_jobs do
        post path, params: { resource_types: types }
      end
      expect(environment.scans.sole.resource_types).to eq(types)

      follow_redirect!
      popup = Nokogiri::HTML(response.body).at_css(".scan-popup")
      expect(popup.text).to include("Scan completed: 0 created · 0 updated. No resources found.")
    end
  end

  it "scans all supported services when the dashboard form omits resource_types" do
    expect(adapter).to receive(:list_resources).with({
      provider: "aws",
      regions: [ environment.region ],
      resource_types: Resource::SERVICES,
      account_wide: true
    }).and_return(resources: [], errors: [])

    perform_enqueued_jobs do
      post path, params: { scan_form: "1" }
    end
    expect(environment.scans.sole.resource_types).to eq(Resource::SERVICES)
  end

  it "shows partial feedback and preserves personalized inventory for a failed service" do
    existing = environment.resources.create!(record.merge(pinned: true, hidden: true))
    original = existing.attributes
    allow(adapter).to receive(:list_resources).and_return(resources: [], errors: [ { resource_type: "ec2", code: "aws_api_error", message: "EC2 unavailable." } ])

    perform_enqueued_jobs do
      post path
    end

    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(environment.scans.sole.status).to eq("partial")
    expect(existing.reload.attributes).to eq(original)
  end

  it "shows safe failure feedback in a transient popup when discovery raises" do
    allow(adapter).to receive(:list_resources).and_raise(StandardError, "private-sdk-value")

    perform_enqueued_jobs do
      post path
    end

    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(environment.scans.sole.status).to eq("failed")
    follow_redirect!
    popup = Nokogiri::HTML(response.body).at_css(".scan-popup")
    expect(popup.text).to include("Scan failed. Previously stored resources were preserved.", "Resource discovery could not be completed.")
    expect(response.body).not_to include("private-sdk-value")

    # Transient popup clears on subsequent reload.
    get dashboard_path(environment_id: environment.id)
    expect(Nokogiri::HTML(response.body).at_css(".scan-popup")).to be_nil
  end

  it "returns 404 for an unknown environment, another workspace, or demo environment" do
    expect(adapter).not_to receive(:list_resources)
    post environment_scans_path(environment_id: 0)
    expect(response).to have_http_status(:not_found)

    other_workspace = Workspace.create!(name: "Other")
    other_env = other_workspace.environments.create!(name: "Other", provider: "aws", region: "us-east-2")
    post environment_scans_path(other_env)
    expect(response).to have_http_status(:not_found)

    demo_env = Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    post environment_scans_path(demo_env)
    expect(response).to have_http_status(:not_found)
  end

  it "does not allow GET to initiate a scan" do
    expect(adapter).not_to receive(:list_resources)
    get path
    expect(response).to have_http_status(:not_found)
    expect(environment.scans).to be_empty
  end

  it "requires a CSRF token when forgery protection is enabled" do
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    expect(adapter).not_to receive(:list_resources)
    post path
    expect(response).to have_http_status(422)
    expect(environment.scans).to be_empty
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  it "accepts the CSRF token generated by the selected environment's scan form" do
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    get dashboard_path(environment_id: environment.id)
    form = Nokogiri::HTML(response.body).at_css("form.scan-form")
    token = form.at_css("input[name=authenticity_token]")["value"]

    perform_enqueued_jobs do
      post form["action"], params: { authenticity_token: token, scan_form: "1", resource_types: %w[ec2] }
    end

    expect(response).to redirect_to(dashboard_path(environment_id: environment.id))
    expect(environment.scans.sole.status).to eq("completed")
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  it "shows one enabled refresh form and the last completed scan for the selected environment" do
    selected = environment
    Scan.delete_all
    Resource.delete_all
    completed_at = 1.hour.ago.change(sec: 0)
    selected.scans.create!(resource_types: %w[ec2 s3], status: "completed",
      started_at: completed_at - 1.minute, completed_at: completed_at)
    selected.scans.create!(resource_types: %w[ec2 s3], status: "partial",
      started_at: 30.minutes.ago, completed_at: 29.minutes.ago,
      error_details: [ { resource_type: "s3", code: "aws_api_error", message: "S3 unavailable." } ])

    get dashboard_path
    document = Nokogiri::HTML(response.body)
    expect(document.css("form[action='#{environment_scans_path(selected)}']").size).to eq(1)
    expect(Time.iso8601(document.at_css(".connected-account-card time")["datetime"]).to_i).to eq(completed_at.to_i)
    ENV["ENABLE_MANUAL_SCANS"] = "false"
    get dashboard_path
    expect(Nokogiri::HTML(response.body).css("form[action$='/scans']")).to be_empty
  end

  it "surfaces partial scan status and Billing IAM Access remediation when Cost Explorer denies read access" do
    cost_error = {
      resource_type: "cost",
      code: "cost_access_denied",
      message: "AWS denied read access to Cost Explorer. Activate IAM user and role access to Billing information in AWS Billing Account Settings."
    }
    allow(adapter).to receive(:list_costs).and_return(costs: [], errors: [ cost_error ])

    perform_enqueued_jobs do
      post path
    end

    expect(environment.scans.sole.status).to eq("partial")
    follow_redirect!
    expect(response).to have_http_status(:ok)

    document = Nokogiri::HTML(response.body)
    expect(document.at_css(".scan-popup[role=alert]").text).to include("Scan partially completed", "COST:", "Billing information")
    expect(document.at_css("#cost-explorer").text).to include(
      "No read access to Cost Explorer",
      "IAM user and role access to Billing information",
      "ReadOnlyAccess",
      "ce:GetCostAndUsage"
    )
  end

  it "surfaces Cost Explorer unavailability guidance when Cost Explorer has no data yet" do
    cost_error = {
      resource_type: "cost",
      code: "cost_unavailable",
      message: "Cost Explorer data is not yet available for this AWS account. Enable Cost Explorer in AWS Billing or retry later."
    }
    allow(adapter).to receive(:list_costs).and_return(costs: [], errors: [ cost_error ])

    perform_enqueued_jobs do
      post path
    end

    expect(environment.scans.sole.status).to eq("partial")
    follow_redirect!
    document = Nokogiri::HTML(response.body)
    expect(document.at_css("#cost-explorer").text).to include("Cost Explorer data unavailable", "24 hours")
  end
end
