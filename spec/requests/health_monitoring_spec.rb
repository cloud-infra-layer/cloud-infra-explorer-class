require "rails_helper"

RSpec.describe "System health signals and inventory filtering", type: :request do
  it "shows Overview health posture, Bedrock cost surge, and filtered at-risk inventory in Demo Mode" do
    load Rails.root.join("db/seeds.rb")

    get root_path
    expect(response).to have_http_status(:ok)

    doc = Nokogiri::HTML(response.body)
    health_panel = doc.at_css(".health-panel")
    expect(health_panel).not_to be_nil
    expect(health_panel.at_css(".health-pill").text.strip).to eq("At Risk")
    expect(health_panel.text).to include("AWS Bedrock spend accelerating", "demo-app-db", "Demo staging server")

    get resources_path(health: "at_risk")
    expect(response).to have_http_status(:ok)
    inv_doc = Nokogiri::HTML(response.body)
    names = inv_doc.css("tbody th[scope='row']").map { |cell| cell.text.strip }
    expect(names).to contain_exactly("Demo staging server", "demo-app-db")
    expect(inv_doc.css("a.console-link").map { |link| link["href"] }).to all(start_with("https://"))
  end

  it "drops unsafe non-HTTPS console_url values and preserves health=at_risk across search" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Health Env", provider: "aws", region: "us-east-1")
    env.resources.create!(
      provider: "aws", service: "ec2", resource_id: "i-unsafe", name: "Unsafe Console Box",
      region: "us-east-1", metadata: { state: "stopped" }, console_url: "javascript:alert(1)"
    )
    env.resources.create!(
      provider: "aws", service: "ec2", resource_id: "i-healthy", name: "Healthy Box",
      region: "us-east-1", metadata: { state: "running", cpu_utilization_pct: "20.0" },
      console_url: "https://us-east-1.console.aws.amazon.com/ec2/home"
    )

    get resources_path(health: "at_risk", q: "Unsafe")
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("tbody th[scope='row']").map(&:text)).to eq([ "Unsafe Console Box" ])
    expect(doc.css("a.console-link")).to be_empty
    expect(doc.at_css("form.inventory-search input[name='health']")["value"]).to eq("at_risk")
  end
end
