require "active_job/test_helper"

World(ActiveJob::TestHelper)

Before do |scenario|
  OmniAuth.config.test_mode = true
  OmniAuth.config.mock_auth[:github] = OmniAuth::AuthHash.new(
    provider: "github",
    uid: "gh-cucumber-1",
    info: { email: "cucumber@example.com", name: "Cucumber User" },
    extra: { raw_info: { email_verified: true } }
  )
  OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
    provider: "google_oauth2",
    uid: "google-cucumber-1",
    info: { email: "cucumber@example.com", name: "Cucumber User" },
    extra: { raw_info: { email_verified: true } }
  )

  next if scenario.source_tag_names.include?("@unauthenticated")

  visit login_path
  click_button "Continue with GitHub"
  user = User.find_by!(email: "cucumber@example.com")
  @current_workspace = user.workspaces.order(:id).first
end

After do
  OmniAuth.config.mock_auth[:github] = nil
  OmniAuth.config.mock_auth[:google_oauth2] = nil
end
