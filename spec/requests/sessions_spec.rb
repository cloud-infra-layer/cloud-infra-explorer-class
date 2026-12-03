require "rails_helper"

RSpec.describe "Authentication and sessions", type: :request do
  it "redirects unauthenticated HTML requests to login and returns 401 for JSON" do
    get root_path
    expect(response).to redirect_to(login_path)

    get dashboard_path, headers: { "Accept" => "application/json" }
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
    expect(response.body).to include("Demo Mode", "Sample Environment", "Google User")
  end

  it "signs out and clears the session" do
    sign_in_via_oauth
    delete logout_path
    expect(response).to redirect_to(login_path)

    get root_path
    expect(response).to redirect_to(login_path)
  end
end
