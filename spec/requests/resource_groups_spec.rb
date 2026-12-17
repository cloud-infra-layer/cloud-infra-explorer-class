require "rails_helper"

RSpec.describe "Resource groups and inventory filters", type: :request do
  it "lets guests filter demo resources by group with member-only health and Bedrock estimates" do
    load Rails.root.join("db/seeds.rb")

    get root_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)

    stack_cards = doc.css(".stack-card")
    expect(stack_cards.size).to eq(3)

    web_card = stack_cards.find { |card| card.text.include?("3-Tier Web Application") }
    worker_card = stack_cards.find { |card| card.text.include?("Async Worker & Log Pipeline") }
    genai_card = stack_cards.find { |card| card.text.include?("GenAI Inference Lab") }

    # Account-level Bedrock cost alert stays on Overview and does not mark worker/genai groups with risks.
    expect(web_card.at_css(".health-pill").text.strip).to eq("1 risk")
    expect(worker_card.at_css(".health-pill").text.strip).to eq("Healthy")
    expect(genai_card.at_css(".health-pill").text.strip).to eq("Healthy")
    expect(genai_card.text).to include("$95.00/mo est.")
    expect(web_card.text).to include("$19.50/mo est.", "1 unestimated")

    web_group = ResourceGroup.find_by!(name: "3-Tier Web Application")
    get resources_path(group_id: web_group.id)
    expect(response).to have_http_status(:ok)

    filter_doc = Nokogiri::HTML(response.body)
    filter_panel = filter_doc.at_css(".group-filter-panel")
    expect(filter_panel).not_to be_nil
    expect(filter_panel.text).to include("3-Tier Web Application", "$19.50/mo est.", "1 unestimated")
    expect(filter_doc.css("thead th").map(&:text)).not_to include("Groups")
    expect(filter_doc.css("tbody th[scope='row']").map(&:text)).to contain_exactly(
      "Demo web server", "demo-app-db", "Demo application assets"
    )
    expect(filter_doc.css("a").map { |el| el.text.strip }).to include("+ New group", "Edit group")

    # Guest can create, edit, and delete demo groups inside session without modifying PostgreSQL rows.
    demo_web = Resource.find_by!(name: "Demo web server")
    expect {
      post resource_groups_path, params: {
        resource_group: { name: "Demo Checkout", summary: "Session group", resource_ids: [ "", demo_web.id.to_s ] }
      }
    }.not_to change(ResourceGroup, :count)
    expect(response).to redirect_to(resources_path(group_id: "demo-1"))
    follow_redirect!
    expect(response.body).to include("Created group Demo Checkout for this session.", "Demo web server")

    # Editing or deleting a seeded group modifies only the visitor's session.
    worker_group = ResourceGroup.find_by!(name: "Async Worker & Log Pipeline")
    patch resource_group_path(web_group), params: {
      resource_group: { name: "Renamed Demo Web", summary: "Edited", resource_ids: [ "", demo_web.id.to_s ] }
    }
    expect(response).to redirect_to(resources_path(group_id: web_group.id))
    expect(web_group.reload.name).to eq("3-Tier Web Application")

    delete resource_group_path(worker_group)
    expect(response).to redirect_to(resources_path)
    expect(ResourceGroup.exists?(worker_group.id)).to be(true)

    get root_path
    overview_cards = Nokogiri::HTML(response.body).css(".stack-card .stack-card-title").map(&:text)
    expect(overview_cards).to include("Renamed Demo Web", "Demo Checkout")
    expect(overview_cards).not_to include("Async Worker & Log Pipeline")
  end

  it "isolates live groups across workspaces and blocks guest access or cross-tenant resource assignments" do
    other_workspace = Workspace.create!(name: "Private Org")
    other_env = other_workspace.environments.create!(name: "Private Cloud", provider: "aws", region: "us-east-1")
    other_res = other_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-priv", name: "Private EC2", region: "us-east-1", metadata: {})
    other_group = other_env.resource_groups.create!(name: "Private Stack")

    # Guest cannot filter, view, edit, or delete live groups, nor create groups when no demo environment exists.
    get resources_path(group_id: other_group.id)
    expect(response).to have_http_status(:not_found)

    get new_resource_group_path
    expect(response).to redirect_to(login_path)

    post resource_groups_path, params: { resource_group: { name: "Injected" } }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)

    # Even with Sample Environment present, a guest cannot access or mutate live groups/resources.
    demo_env = Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    get edit_resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    patch resource_group_path(other_group), params: { resource_group: { name: "Hijacked" } }
    expect(response).to have_http_status(:not_found)
    expect(other_group.reload.name).to eq("Private Stack")

    post resource_groups_path, params: { resource_group: { environment_id: other_env.id, name: "Live Inject" } }
    expect(response).to have_http_status(:not_found)

    post resource_groups_path, params: { resource_group: { environment_id: demo_env.id, name: "Cross", resource_ids: [ other_res.id ] } }
    expect(response).to have_http_status(:not_found)

    # Signed-in user in another workspace cannot view, edit, delete, or attach resources from another workspace.
    auth = sign_in_via_oauth
    my_env = auth.fetch(:workspace).environments.create!(name: "My Cloud", provider: "aws", region: "us-east-1")
    my_group = my_env.resource_groups.create!(name: "My Stack")

    get resources_path(environment_id: my_env.id, group_id: other_group.id)
    expect(response).to have_http_status(:not_found)

    get edit_resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    delete resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    patch resource_group_path(my_group), params: {
      resource_group: { name: "My Stack", resource_ids: [ other_res.id ] }
    }
    expect(response).to have_http_status(:not_found)
    expect(my_group.reload.resources).to be_empty
  end

  it "supports live group CRUD, adding/dropping members on edit, HTML escaping, and safe environment disconnect" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Live Team Env", provider: "aws", region: "us-east-2")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-live-1", name: "App Node", region: "us-east-2",
      metadata: { "state" => "running", "estimated_monthly_cost_usd" => "15.00" })
    rds = env.resources.create!(provider: "aws", service: "rds", resource_id: "db-live-1", name: "Main DB", region: "us-east-2",
      metadata: { "multi_az" => "false", "estimated_monthly_cost_usd" => "12.00" })

    get new_resource_group_path(environment_id: env.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("App Node", "Main DB")

    xss = "<script>alert('stack')</script>"
    post resource_groups_path, params: {
      resource_group: {
        environment_id: env.id,
        name: xss,
        summary: xss,
        resource_ids: [ "", ec2.id.to_s, rds.id.to_s ]
      }
    }
    created = env.resource_groups.sole
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))
    expect(created.resources).to contain_exactly(ec2, rds)

    get resources_path(environment_id: env.id, group_id: created.id)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("main script")).to be_empty
    expect(response.body).to include("&lt;script&gt;")
    expect(doc.at_css(".group-filter-panel").text).to include("$27.00/mo est.")
    expect(doc.css("tbody th[scope='row']").map(&:text)).to contain_exactly("App Node", "Main DB")

    get edit_resource_group_path(created)
    expect(response).to have_http_status(:ok)
    edit_doc = Nokogiri::HTML(response.body)
    expect(edit_doc.css("input[type='checkbox'][checked]").map { |input| input["value"] }).to contain_exactly(
      ec2.id.to_s, rds.id.to_s
    )

    # Drop App Node and keep Main DB via Edit Group form
    patch resource_group_path(created), params: {
      resource_group: { name: "Checkout Service", summary: "Updated summary", resource_ids: [ "", rds.id.to_s ] }
    }
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))
    expect(created.reload.name).to eq("Checkout Service")
    expect(created.resources).to contain_exactly(rds)

    # Disconnecting the environment deletes groups and memberships cleanly without FK errors.
    expect {
      delete environment_path(env)
    }.to change(Environment, :count).by(-1)
      .and change(ResourceGroup, :count).by(-1)
      .and change(ResourceGroupMembership, :count).by(-1)
    expect(response).to redirect_to(environments_path)
  end

  it "validates group forms, supports clearing all members on edit, and allows deleting a single group" do
    auth = sign_in_via_oauth
    get new_resource_group_path
    expect(response).to redirect_to(environments_path)

    env = auth.fetch(:workspace).environments.create!(name: "Validation Env", provider: "aws", region: "us-east-1")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-val", name: "Val Box", region: "us-east-1", metadata: {})

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "", resource_ids: [ ec2.id ] } }
    expect(response).to have_http_status(:unprocessable_entity)

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "Temp Group", resource_ids: [ ec2.id ] } }
    group = env.resource_groups.sole
    expect(group.resources).to contain_exactly(ec2)

    patch resource_group_path(group), params: { resource_group: { name: "" } }
    expect(response).to have_http_status(:unprocessable_entity)

    patch resource_group_path(group), params: { resource_group: { name: "Temp Group", resource_ids: [ "" ] } }
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: group.id))
    expect(group.reload.resources).to be_empty

    expect {
      delete resource_group_path(group)
    }.to change(ResourceGroup, :count).by(-1)
    expect(response).to redirect_to(resources_path(environment_id: env.id))
  end

  it "renders unified filter tokens and switches groups in inventory without Groups table column or Save as group" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Token Bar Env", provider: "aws", region: "us-east-1")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-e1", name: "Web East", region: "us-east-1", metadata: { state: "running" })
    env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-w1", name: "Web West", region: "us-west-2", metadata: { state: "running" })
    group = env.resource_groups.create!(name: "East Compute Fleet")
    group.resource_group_memberships.create!(resource: ec2)

    get resources_path(environment_id: env.id, category: "compute", region: "us-east-1")
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css(".active-filter-tokens").text).to include("Category:", "Compute", "Region:", "us-east-1", "Clear filters")
    expect(doc.css(".inventory-group-options a").map(&:text).join(" ")).to include("East Compute Fleet")
    expect(doc.css("thead th").map(&:text)).not_to include("Groups")
    expect(doc.text).not_to include("Save as group")

    get resources_path(environment_id: env.id, group_id: group.id)
    expect(response).to have_http_status(:ok)
    group_doc = Nokogiri::HTML(response.body)
    expect(group_doc.at_css(".active-filter-tokens").text).to include("Group:", "East Compute Fleet")
    expect(group_doc.css("tbody th[scope='row']").map(&:text)).to eq([ "Web East" ])
    delete_form = group_doc.at_css(".group-filter-panel form[method='post']")
    expect(delete_form["data-controller"]).to eq("confirm")
    expect(delete_form["data-action"]).to eq("submit->confirm#submit")
    expect(delete_form["data-confirm-message-value"]).to include("East Compute Fleet")
  end

  it "excludes hidden resources from Overview Resource Groups cards consistently with System Health and Service Categories" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Hidden Sync Env", provider: "aws", region: "us-east-2")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-hidden", name: "Stopped Box",
      region: "us-east-2", hidden: true, metadata: { "state" => "stopped", "estimated_monthly_cost_usd" => "7.50" })
    s3 = env.resources.create!(provider: "aws", service: "s3", resource_id: "b-visible", name: "Visible Bucket",
      region: "us-east-2", hidden: false, metadata: {})
    group = env.resource_groups.create!(name: "Mixed Group")
    group.resource_group_memberships.create!(resource: ec2)
    group.resource_group_memberships.create!(resource: s3)

    get root_path(environment_id: env.id)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css(".health-panel").text).to include("No active risk signals")
    stack_card = doc.at_css(".stack-card")
    expect(stack_card.at_css(".health-pill").text.strip).to eq("Healthy")
    expect(stack_card.text).to include("1 resource", "No member cost estimates")
    expect(stack_card.text).not_to include("$7.50")
  end

  it "simulates a session-only Refresh resources scan in Demo Mode" do
    load Rails.root.join("db/seeds.rb")

    get root_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("form[action='#{demo_scan_path}'] button").map(&:text)).to include("Refresh resources")
    expect(doc.at_css(".connected-account-card .account-update").text).to include("—")

    post demo_scan_path
    expect(response).to redirect_to(root_path)
    follow_redirect!
    expect(response.body).to include("Demo scan completed: 0 created · 10 updated in this session.")
    expect(Nokogiri::HTML(response.body).css(".connected-account-card .account-update time")).not_to be_empty
  end
end
