module AuthHelpers
  def create_workspace_user(name: "Test User", email: "user@example.com", provider: "github", uid: "gh-123")
    user = User.create!(email: email, name: name)
    user.user_identities.create!(provider: provider, uid: uid)
    workspace = Workspace.create!(name: "#{name}'s Workspace")
    workspace.workspace_memberships.create!(user: user, role: "owner")
    { user: user, workspace: workspace }
  end

  def sign_in_via_oauth(provider: :github, uid: "gh-test-1", email: "tester@example.com", name: "Test User")
    OmniAuth.config.mock_auth[provider] = OmniAuth::AuthHash.new(
      provider: provider.to_s,
      uid: uid,
      info: { email: email, name: name, image: nil },
      extra: { raw_info: { email_verified: true } }
    )

    if respond_to?(:visit)
      visit login_path
      button_label = provider == :google_oauth2 ? "Continue with Google" : "Continue with GitHub"
      click_button button_label
    else
      post "/auth/#{provider}/callback"
    end

    user = User.find_by!(email: email.downcase)
    { user: user, workspace: user.workspaces.order(:id).first }
  end
end

RSpec.configure do |config|
  config.include AuthHelpers, type: :request
  config.include AuthHelpers, type: :feature

  config.before(:each) do
    OmniAuth.config.test_mode = true
  end

  config.after(:each) do
    OmniAuth.config.mock_auth[:github] = nil
    OmniAuth.config.mock_auth[:google_oauth2] = nil
  end
end
