require "rails_helper"

RSpec.describe "System health signals and inventory filtering", type: :request do
  it "shows Overview health posture, Bedrock cost surge, and filtered at-risk inventory in Demo Mode" do
    load Rails.root.join("db/seeds.rb")

    get root_path
    expect(response).to have_http_status(:ok)

    doc = Nokogiri::HTML(response.body)
    health_panel = doc.at_css(".health-panel")
    expect(health_panel).not_to be_nil
    expect(health_panel.at_css(".health-panel-header .health-pill")).to be_nil
    expect(health_panel.text).to include("1 critical", "2 warnings", "AWS Bedrock spend accelerating", "demo-app-db", "Demo staging server")
    expect(doc.at_css("a.category-card[href*='databases']").text).to include("MySQL, PostgreSQL")

    get resources_path(health: "at_risk")
    expect(response).to have_http_status(:ok)
    inv_doc = Nokogiri::HTML(response.body)
    names = inv_doc.css("tbody th[scope='row']").map { |cell| cell.text.strip }
    expect(names).to contain_exactly("Demo staging server", "demo-app-db")
    expect(inv_doc.css("details.resource-health-details summary .health-pill").map { |el| el.text.strip }).to all(include("Warning"))
    expect(inv_doc.css("details.resource-health-details .health-details-body").map(&:text).join(" ")).to include("Single-AZ")
    expect(inv_doc.at_css(".inventory-footer-actions a.cost-chart-range").text.strip).to eq("Back to overview")
    expect(inv_doc.css("details.filter-popover.filter-popover--right summary").map(&:text).join).to include("Health")
    expect(inv_doc.css("a.console-link")).to be_empty
    expect(inv_doc.css("form[action='#{demo_console_path}'] button.console-link--button").map(&:text)).to all(eq("AWS Console"))

    post demo_console_path, params: { health: "at_risk" }
    expect(response).to redirect_to(resources_path(health: "at_risk"))
    follow_redirect!
    expect(response.body).to include("Sample resources are simulated for Demo Mode and do not exist in AWS Console.", "Sign in")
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
    expect(doc.css("nav.inventory-health-filters")).to be_empty
    expect(doc.at_css(".active-filter-tokens").text).to include("Health:", "At risk")
    expect(doc.css("tbody th[scope='row']").map(&:text)).to eq([ "Unsafe Console Box" ])
    expect(doc.css("a.console-link")).to be_empty
    expect(doc.at_css("form.inventory-search input[name='health']")["value"]).to eq("at_risk")

    get resources_path(q: "Healthy")
    live_doc = Nokogiri::HTML(response.body)
    expect(live_doc.css("a.console-link").map { |link| link["href"] }).to eq([ "https://us-east-1.console.aws.amazon.com/ec2/home" ])
  end

  it "formats $0 Cost Explorer Y-axis ticks without duplicates and never doubles AWS prefixes" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Free Tier Env", provider: "aws", region: "us-east-1")
    env.cost_snapshots.create!(
      period_start: Date.new(2026, 12, 1),
      period_end: Date.new(2026, 12, 31),
      granularity: "MONTHLY",
      service_code: "AWS Cost Explorer",
      amount: "0.00",
      currency: "USD"
    )

    get root_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.text).to include("AWS Cost Explorer")
    expect(doc.text).not_to include("AWS AWS Cost Explorer")
    y_labels = doc.css(".cost-chart-svg text.cost-chart-label[text-anchor='end']").map { |el| el.text.strip }
    expect(y_labels).to eq(%w[$1 $2 $3 $4])
  end
end
