ENV["RAILS_ENV"] ||= "test"
require "simplecov"
SimpleCov.start "rails" do
  command_name "Minitest"
end
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/postgresql_referential_integrity"

OmniAuth.config.test_mode = true

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    parallelize_setup do |worker|
      SimpleCov.command_name "Minitest-#{worker}"
    end

    parallelize_teardown do |_worker|
      SimpleCov.result
    end

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    def mock_oauth_for(user = users(:alice))
      OmniAuth.config.mock_auth[:github] = OmniAuth::AuthHash.new(
        provider: "github",
        uid: "gh-alice-1",
        info: { email: user.email, name: user.name },
        extra: { raw_info: { email_verified: true } }
      )
    end
  end
end

class ActionDispatch::IntegrationTest
  setup do
    sign_in_as_default_user
  end

  def sign_in_as_default_user(user = users(:alice))
    mock_oauth_for(user)
    post "/auth/github/callback"
  end
end
