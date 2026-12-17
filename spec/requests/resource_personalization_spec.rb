require "rails_helper"

RSpec.describe "Resource personalization writes", type: :request do
  let!(:auth) { sign_in_via_oauth }
  let(:workspace) { auth.fetch(:workspace) }
  let(:environment) { workspace.environments.create!(name: "Protected actions", provider: "aws", region: "us-east-1") }
  let(:resource) do
    environment.resources.create!(provider: "aws", service: "ec2", resource_id: "i-protected",
      name: "Protected server", metadata: {})
  end

  around do |example|
    keys = %w[ENABLE_RESOURCE_PERSONALIZATION ENABLE_MANUAL_SCANS]
    original = keys.to_h { |key| [ key, ENV[key] ] }
    ENV["ENABLE_RESOURCE_PERSONALIZATION"] = "true"
    ENV["ENABLE_MANUAL_SCANS"] = "false"
    example.run
  ensure
    original.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  before do
    expect(CloudProvider::Adapter).not_to receive(:new)
    expect(ScanCoordinator).not_to receive(:new)
  end

  { pin: [ :pinned, true ], unpin: [ :pinned, false ], hide: [ :hidden, true ], restore: [ :hidden, false ] }.each do |action, (attribute, value)|
    context action.to_s do
      let(:path) { public_send("#{action}_resource_path", resource) }

      it "sets only its intended state and is safe to repeat with scanning disabled" do
        resource.update!(attribute => !value)
        original = resource.reload.attributes.except(attribute.to_s, "updated_at")
        2.times do
          patch path, params: { resource: { name: "Injected", pinned: !value, hidden: !value }, return_to: "https://example.com" }
          expect(response).to have_http_status(:see_other)
          expect(response).to redirect_to(resources_path)
          expect(resource.reload[attribute]).to eq(value)
          expect(resource.attributes.except(attribute.to_s, "updated_at")).to eq(original)
        end
      end

      it "returns 404 when personalization is disabled" do
        original = resource.attributes
        ENV["ENABLE_RESOURCE_PERSONALIZATION"] = "false"
        patch path
        expect(response).to have_http_status(:not_found)
        expect(resource.reload.attributes).to eq(original)
      end

      it "does not expose the action through GET" do
        original = resource.attributes
        get path
        expect(response).to have_http_status(:not_found)
        expect(resource.reload.attributes).to eq(original)
      end
    end
  end

  it "finds hidden resources for restoration and preserves their pin" do
    resource.update!(pinned: true, hidden: true)
    patch restore_resource_path(resource)
    expect(resource.reload).not_to be_hidden
    expect(resource).to be_pinned
  end

  it "redirects only to a listing with validated filters" do
    patch hide_resource_path(resource), params: {
      q: "  server ", service: "ec2", pinned: "1", return_to: "https://example.com"
    }
    expect(response).to redirect_to(resources_path(q: "server", service: "ec2", pinned: "1"))
    expect(resource.reload).to be_hidden

    patch restore_resource_path(resource), params: {
      q: [ "server" ], service: "unsupported", visibility: { url: "https://example.com" }, pinned: "yes"
    }
    expect(response).to redirect_to(resources_path)
    expect(resource.reload).not_to be_hidden
  end

  it "returns 404 for a missing resource, another workspace's resource, or demo resource while live" do
    environment
    patch pin_resource_path(id: 0)
    expect(response).to have_http_status(:not_found)

    other_workspace = Workspace.create!(name: "Other")
    other_env = other_workspace.environments.create!(name: "Other env", provider: "aws", region: "us-east-1")
    other_resource = other_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-other", name: "Other", metadata: {})
    patch pin_resource_path(other_resource)
    expect(response).to have_http_status(:not_found)

    demo_env = Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    demo_resource = demo_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-demo", name: "Demo", metadata: {})
    patch pin_resource_path(demo_resource)
    expect(response).to have_http_status(:not_found)
  end

  it "stores pin and hide state only in session when the workspace is in Demo Mode" do
    environment.destroy!
    demo_env = Environment.demo.order(:id).first || Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    Resource.where(environment_id: demo_env.id).delete_all
    demo_web = demo_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-demo-web", name: "Alpha Web", metadata: {})
    demo_other = demo_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-demo-other", name: "Aaa Other", metadata: {})

    patch pin_resource_path(demo_web)
    expect(response).to have_http_status(:see_other)
    expect(flash[:notice]).to eq("Resource pinned for this session.")
    expect(demo_web.reload).to have_attributes(pinned: false, hidden: false)

    get resources_path
    doc = Nokogiri::HTML(response.body)
    names = doc.css("tbody tr th").map { |cell| cell.text.strip }
    expect(names).to eq([ "Alpha Web", "Aaa Other" ])

    patch hide_resource_path(demo_web)
    expect(flash[:notice]).to eq("Resource hidden from your current session.")
    expect(demo_web.reload).to have_attributes(pinned: false, hidden: false)

    get dashboard_path
    compute_count = Nokogiri::HTML(response.body)
      .at_css("a.category-card[href='#{resources_path(category: 'compute')}'] .resource-count").text.strip
    expect(compute_count).to eq("1 resource")

    get resources_path(visibility: "hidden")
    expect(Nokogiri::HTML(response.body).css("tbody tr th").map { |c| c.text.strip }).to eq([ "Alpha Web" ])

    patch restore_resource_path(demo_web)
    expect(flash[:notice]).to eq("Resource restored to your current session.")
    patch unpin_resource_path(demo_web)
    expect(flash[:notice]).to eq("Resource unpinned for this session.")
    get resources_path(visibility: "visible")
    expect(Nokogiri::HTML(response.body).css("tbody tr th").map { |c| c.text.strip }).to eq([ "Aaa Other", "Alpha Web" ])
    expect(demo_other.reload).to have_attributes(pinned: false, hidden: false)
  end

  it "keeps resource reads available when personalization is disabled" do
    ENV["ENABLE_RESOURCE_PERSONALIZATION"] = "false"
    get resources_path
    expect(response).to have_http_status(:ok)
  end

  it "rejects tokenless writes when Rails CSRF protection is enabled" do
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    original = resource.attributes
    patch pin_resource_path(resource)
    expect(response).to have_http_status(422)
    expect(resource.reload.attributes).to eq(original)
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end
end
