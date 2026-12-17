require "rails_helper"

RSpec.describe "Authentication and guest Demo Mode", type: :request do
  it "serves Demo Mode at root and inventory to unauthenticated guests without exposing live accounts" do
    demo_env = Environment.demo.order(:id).first || Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    Resource.where(environment_id: demo_env.id).delete_all
    demo_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-demo-guest", name: "Demo web server", region: "us-east-1", metadata: { state: "running" })
    other_workspace = Workspace.create!(name: "Private Team")
    live_env = other_workspace.environments.create!(name: "Private Prod", provider: "aws", region: "us-east-2")
    live_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-private", name: "Private Prod Box", region: "us-east-2", metadata: {})

    [ root_path, dashboard_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Demo Mode", "Sample Environment", "Sign in")
      expect(response.body).not_to include("Connect Account", "Cloud Accounts", "Private Prod")
    end

    get resources_path(environment_id: live_env.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Demo web server", "Sign in")
    expect(response.body).not_to include("Private Prod Box", "Connect Account")
  end

  it "allows guest session-only pin and hide for demo resources while blocking live resources" do
    previous = ENV["ENABLE_RESOURCE_PERSONALIZATION"]
    ENV["ENABLE_RESOURCE_PERSONALIZATION"] = "true"

    demo_env = Environment.demo.order(:id).first || Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    Resource.where(environment_id: demo_env.id).delete_all
    demo_resource = demo_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-demo-pin", name: "Demo Box", region: "us-east-1", metadata: {})
    live_workspace = Workspace.create!(name: "Live Team")
    live_env = live_workspace.environments.create!(name: "Live Account", provider: "aws", region: "us-east-1")
    live_resource = live_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-live-pin", name: "Live Box", region: "us-east-1", metadata: {})

    patch pin_resource_path(demo_resource)
    expect(response).to have_http_status(:see_other)
    expect(flash[:notice]).to eq("Resource pinned for this session.")
    expect(demo_resource.reload.pinned?).to be(false)

    get resources_path(pinned: "1")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Demo Box")

    patch pin_resource_path(live_resource)
    expect(response).to have_http_status(:not_found)
    expect(live_resource.reload.pinned?).to be(false)
  ensure
    previous.nil? ? ENV.delete("ENABLE_RESOURCE_PERSONALIZATION") : ENV["ENABLE_RESOURCE_PERSONALIZATION"] = previous
  end

  it "redirects unauthenticated HTML requests for protected routes to login and returns 401 for JSON" do
    live_workspace = Workspace.create!(name: "Protected Team")
    live_env = live_workspace.environments.create!(name: "Protected Account", provider: "aws", region: "us-east-1")

    [ environments_path, new_environment_path ].each do |protected_path|
      get protected_path
      expect(response).to redirect_to(login_path)

      get protected_path, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
    end

    post environment_scans_path(live_env), headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
  end

  it "renders Google and GitHub OAuth sign-in buttons on /login" do
    get login_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Continue with Google", "Continue with GitHub")
  end

  it "signs in via Google OAuth and shows demo mode when no live accounts exist" do
    Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)

    sign_in_via_oauth(provider: :google_oauth2, uid: "g-login-1", email: "google-user@example.com", name: "Google User")
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Demo Mode", "Sample Environment", "Google User", "Connect Account")
  end

  it "signs out and returns to guest Demo Mode while protecting live account routes" do
    Environment.create!(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true)
    sign_in_via_oauth
    delete logout_path
    expect(response).to redirect_to(login_path)

    get root_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Demo Mode", "Sign in")

    get environments_path
    expect(response).to redirect_to(login_path)
  end
end
