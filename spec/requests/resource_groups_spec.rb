require "rails_helper"

RSpec.describe "Resource groups and inventory tags", type: :request do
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
    expect(filter_doc.css("tbody th[scope='row']").map(&:text)).to contain_exactly(
      "Demo web server", "demo-app-db", "Demo application assets"
    )
    expect(filter_doc.css(".group-assign-details")).to be_empty
    expect(filter_doc.css("a").map { |el| el.text.strip }).not_to include("Edit group", "+ New group")
  end

  it "isolates live groups across workspaces and blocks guest access or mutations on live groups" do
    other_workspace = Workspace.create!(name: "Private Org")
    other_env = other_workspace.environments.create!(name: "Private Cloud", provider: "aws", region: "us-east-1")
    other_res = other_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-priv", name: "Private EC2", region: "us-east-1", metadata: {})
    other_group = other_env.resource_groups.create!(name: "Private Stack")
    other_membership = other_group.resource_group_memberships.create!(resource: other_res)

    # Guest cannot filter by live groups or create/modify groups or memberships.
    get resources_path(group_id: other_group.id)
    expect(response).to have_http_status(:not_found)

    get new_resource_group_path
    expect(response).to redirect_to(login_path)

    post resource_groups_path, params: { resource_group: { name: "Injected" } }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)

    post resource_group_memberships_path, params: { resource_group_id: other_group.id, resource_id: other_res.id },
      headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)

    # Signed-in user in another workspace cannot filter, edit, delete, or assign across workspaces.
    auth = sign_in_via_oauth
    my_env = auth.fetch(:workspace).environments.create!(name: "My Cloud", provider: "aws", region: "us-east-1")
    my_group = my_env.resource_groups.create!(name: "My Stack")

    get resources_path(environment_id: my_env.id, group_id: other_group.id)
    expect(response).to have_http_status(:not_found)

    get edit_resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    delete resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    post resource_group_memberships_path, params: {
      resource_group_id: my_group.id,
      resource_id: other_res.id
    }
    expect(response).to have_http_status(:not_found)
    expect(my_group.resource_group_memberships).to be_empty

    delete resource_group_membership_path(other_membership)
    expect(response).to have_http_status(:not_found)
  end

  it "supports live group CRUD, inline inventory tagging/untagging, HTML escaping, and safe environment disconnect" do
    auth = sign_in_via_oauth
    env = auth.fetch(:workspace).environments.create!(name: "Live Team Env", provider: "aws", region: "us-east-2")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-live-1", name: "App Node", region: "us-east-2",
      metadata: { "state" => "running", "estimated_monthly_cost_usd" => "15.00" })
    rds = env.resources.create!(provider: "aws", service: "rds", resource_id: "db-live-1", name: "Main DB", region: "us-east-2",
      metadata: { "multi_az" => "false", "estimated_monthly_cost_usd" => "12.00" })

    get new_resource_group_path(environment_id: env.id)
    expect(response).to have_http_status(:ok)

    xss = "<script>alert('stack')</script>"
    post resource_groups_path, params: {
      resource_group: {
        environment_id: env.id,
        name: xss,
        summary: xss
      }
    }
    created = env.resource_groups.sole
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))

    post resource_group_memberships_path, params: {
      resource_group_id: created.id,
      resource_id: ec2.id,
      environment_id: env.id,
      group_id: created.id
    }
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))

    post resource_group_memberships_path, params: {
      resource_group_id: created.id,
      resource_id: rds.id,
      environment_id: env.id,
      group_id: created.id
    }

    get resources_path(environment_id: env.id, group_id: created.id)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("main script")).to be_empty
    expect(response.body).to include("&lt;script&gt;")
    expect(doc.at_css(".group-filter-panel").text).to include("$27.00/mo est.")
    expect(doc.css("tbody th[scope='row']").map(&:text)).to contain_exactly("App Node", "Main DB")

    patch resource_group_path(created), params: {
      resource_group: { name: "Checkout Service", summary: "Updated summary" }
    }
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))
    expect(created.reload.name).to eq("Checkout Service")

    membership = created.resource_group_memberships.find_by!(resource: ec2)
    delete resource_group_membership_path(membership, environment_id: env.id, group_id: created.id)
    expect(response).to redirect_to(resources_path(environment_id: env.id, group_id: created.id))
    expect(created.resource_group_memberships.count).to eq(1)

    # Disconnecting the environment deletes groups and memberships cleanly without FK errors.
    expect {
      delete environment_path(env)
    }.to change(Environment, :count).by(-1)
      .and change(ResourceGroup, :count).by(-1)
      .and change(ResourceGroupMembership, :count).by(-1)
    expect(response).to redirect_to(environments_path)
  end

  it "validates group forms and allows deleting a single group" do
    auth = sign_in_via_oauth
    get new_resource_group_path
    expect(response).to redirect_to(environments_path)

    env = auth.fetch(:workspace).environments.create!(name: "Validation Env", provider: "aws", region: "us-east-1")

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "" } }
    expect(response).to have_http_status(:unprocessable_entity)

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "Temp Group" } }
    group = env.resource_groups.sole

    patch resource_group_path(group), params: { resource_group: { name: "" } }
    expect(response).to have_http_status(:unprocessable_entity)

    expect {
      delete resource_group_path(group)
    }.to change(ResourceGroup, :count).by(-1)
    expect(response).to redirect_to(resources_path(environment_id: env.id))
  end
end
