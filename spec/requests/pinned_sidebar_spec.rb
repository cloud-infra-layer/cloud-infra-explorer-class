require "rails_helper"

RSpec.describe "Pinned resource sidebar", type: :request do
  let!(:auth) { sign_in_via_oauth }
  let(:workspace) { auth.fetch(:workspace) }
  let!(:environment) { workspace.environments.create!(name: "Sidebar account", provider: "aws", region: "us-east-1") }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("ENABLE_RESOURCE_PERSONALIZATION").and_return("true")
  end

  def resource(name, **attributes)
    environment.resources.create!(
      { provider: "aws", service: "ec2", resource_id: name, name: name,
        region: "us-east-1", metadata: {} }.merge(attributes)
    )
  end

  def sidebar
    Nokogiri::HTML(response.body).at_css("aside.pinned-sidebar")
  end

  it "shows visible pins across overview and filtered inventory" do
    pin = resource("i-important", pinned: true)
    resource("i-hidden", pinned: true, hidden: true)
    resource("i-ordinary")
    get root_path
    expect(sidebar.text).to include(pin.name)
    expect(sidebar.text).not_to include("i-hidden", "i-ordinary")
    get resources_path, params: { q: "no-match" }
    expect(sidebar.text).to include(pin.name)
    expect(sidebar.at_css(".pinned-sidebar-link")["href"]).to end_with("#resource_#{pin.id}")
  end

  it "reflects pinning and unpinning on the next render" do
    pin = resource("i-important")
    patch pin_resource_path(pin)
    follow_redirect!
    expect(sidebar.text).to include(pin.name)
    patch unpin_resource_path(pin), params: { sidebar_return: "overview" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
    expect(sidebar.text).to include("Pin resources for quick access.")
    expect(pin.reload.pinned?).to be(false)
  end

  it "limits pins to the selected account" do
    resource("i-first", pinned: true)
    other = workspace.environments.create!(name: "Other account", provider: "aws", region: "us-east-1")
    other.resources.create!(provider: "aws", service: "ec2", resource_id: "i-other",
      name: "Other pin", region: "us-east-1", metadata: {}, pinned: true)
    get resources_path, params: { environment_id: environment.id }
    expect(sidebar.text).to include("i-first")
    expect(sidebar.text).not_to include("Other pin")
    get resources_path, params: { environment_id: other.id }
    expect(sidebar.text).to include("Other pin")
    expect(sidebar.text).not_to include("i-first")
  end

  it "does not render the sidebar when personalization is disabled" do
    allow(ENV).to receive(:[]).with("ENABLE_RESOURCE_PERSONALIZATION").and_return("false")
    get root_path
    expect(sidebar).to be_nil
  end
end
