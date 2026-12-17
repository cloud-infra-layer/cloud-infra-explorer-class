require "rails_helper"

RSpec.describe "Pedagogical resource stacks", type: :request do
  it "lets guests inspect seeded stacks with member-only health, Bedrock estimates, and role ordering" do
    load Rails.root.join("db/seeds.rb")

    get root_path
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)

    stack_cards = doc.css(".stack-card")
    expect(stack_cards.size).to eq(3)

    web_card = stack_cards.find { |card| card.text.include?("3-Tier Web Application") }
    worker_card = stack_cards.find { |card| card.text.include?("Async Worker & Log Pipeline") }
    genai_card = stack_cards.find { |card| card.text.include?("GenAI Inference Lab") }

    # Account-level Bedrock cost alert stays on Overview and does not mark worker/genai stacks At Risk.
    expect(web_card.at_css(".health-pill").text.strip).to eq("Needs Attention")
    expect(worker_card.at_css(".health-pill").text.strip).to eq("Healthy")
    expect(genai_card.at_css(".health-pill").text.strip).to eq("Healthy")
    expect(genai_card.text).to include("$95.00/mo est.")
    expect(web_card.text).to include("$19.50/mo est.", "1 unestimated")

    web_group = ResourceGroup.find_by!(name: "3-Tier Web Application")
    get resource_group_path(web_group)
    expect(response).to have_http_status(:ok)

    detail_doc = Nokogiri::HTML(response.body)
    roles = detail_doc.css(".role-label-badge").map(&:text)
    expect(roles).to eq([ "Web Tier", "Primary DB", "Asset Store" ])
    expect(detail_doc.text).to include("no estimate", "Architecture Notes")
    expect(detail_doc.css("form")).to be_empty
  end

  it "isolates live groups across workspaces and blocks guest access or mutations on live groups" do
    other_workspace = Workspace.create!(name: "Private Org")
    other_env = other_workspace.environments.create!(name: "Private Cloud", provider: "aws", region: "us-east-1")
    other_res = other_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-priv", name: "Private EC2", region: "us-east-1", metadata: {})
    other_group = other_env.resource_groups.create!(name: "Private Stack", group_type: "application")

    # Guest cannot view live groups or create/modify groups.
    get resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    get new_resource_group_path
    expect(response).to redirect_to(login_path)

    post resource_groups_path, params: { resource_group: { name: "Injected" } }, headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)

    # Signed-in user in another workspace cannot view, edit, delete, or assign across workspaces.
    auth = sign_in_via_oauth
    my_env = auth.fetch(:workspace).environments.create!(name: "My Cloud", provider: "aws", region: "us-east-1")
    my_group = my_env.resource_groups.create!(name: "My Stack", group_type: "application")

    get resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    get edit_resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    delete resource_group_path(other_group)
    expect(response).to have_http_status(:not_found)

    post add_member_resource_group_path(my_group), params: {
      membership: { resource_id: other_res.id, role_label: "Cross Tenant" }
    }
    expect(response).to have_http_status(:not_found)
    expect(my_group.resource_group_memberships).to be_empty
  end

  it "supports live stack CRUD, member assignment, HTML escaping, and safe environment disconnect" do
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
        group_type: "blueprint",
        summary: xss,
        learning_objective: xss
      }
    }
    created = env.resource_groups.sole
    expect(response).to redirect_to(resource_group_path(created))

    post add_member_resource_group_path(created), params: {
      membership: { resource_id: ec2.id, role_label: "App #{xss}", notes: xss }
    }
    post add_member_resource_group_path(created), params: {
      membership: { resource_id: rds.id, role_label: "Database", notes: "Single-AZ check" }
    }
    expect(created.resource_group_memberships.order(:position).pluck(:position)).to eq([ 0, 1 ])

    get resource_group_path(created)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    expect(doc.css("main script")).to be_empty
    expect(response.body).to include("&lt;script&gt;")
    expect(doc.text).to include("$27.00/mo est.")

    patch resource_group_path(created), params: {
      resource_group: { name: "Checkout Blueprint", group_type: "blueprint", summary: "Updated summary", learning_objective: "Check Single-AZ" }
    }
    expect(response).to redirect_to(resource_group_path(created))
    expect(created.reload.name).to eq("Checkout Blueprint")

    membership = created.resource_group_memberships.find_by!(resource: ec2)
    delete remove_member_resource_group_path(created, membership_id: membership.id)
    expect(response).to redirect_to(resource_group_path(created))
    expect(created.resource_group_memberships.count).to eq(1)

    # Disconnecting the environment deletes stacks and memberships cleanly without FK errors.
    expect {
      delete environment_path(env)
    }.to change(Environment, :count).by(-1)
      .and change(ResourceGroup, :count).by(-1)
      .and change(ResourceGroupMembership, :count).by(-1)
    expect(response).to redirect_to(environments_path)
  end

  it "validates stack forms, rejects invalid memberships, and allows deleting a single stack" do
    auth = sign_in_via_oauth
    get new_resource_group_path
    expect(response).to redirect_to(environments_path)

    env = auth.fetch(:workspace).environments.create!(name: "Validation Env", provider: "aws", region: "us-east-1")
    ec2 = env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-val", name: "Val Box", region: "us-east-1", metadata: {})

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "", group_type: "application" } }
    expect(response).to have_http_status(:unprocessable_entity)

    post resource_groups_path, params: { resource_group: { environment_id: env.id, name: "Temp Stack", group_type: "application" } }
    group = env.resource_groups.sole

    patch resource_group_path(group), params: { resource_group: { name: "" } }
    expect(response).to have_http_status(:unprocessable_entity)

    post add_member_resource_group_path(group), params: { membership: { resource_id: ec2.id, role_label: "" } }
    expect(response).to redirect_to(resource_group_path(group))
    expect(flash[:alert]).to include("Role label")

    expect {
      delete resource_group_path(group)
    }.to change(ResourceGroup, :count).by(-1)
    expect(response).to redirect_to(dashboard_path(environment_id: env.id))
  end
end
