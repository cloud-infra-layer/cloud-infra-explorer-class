Rails.application.config.middleware.use OmniAuth::Builder do
  provider :google_oauth2,
    ENV.fetch("GOOGLE_CLIENT_ID", nil),
    ENV.fetch("GOOGLE_CLIENT_SECRET", nil),
    scope: "email,profile",
    prompt: "select_account"

  provider :github,
    ENV.fetch("GITHUB_CLIENT_ID", nil),
    ENV.fetch("GITHUB_CLIENT_SECRET", nil),
    scope: "user:email"
end

OmniAuth.config.allowed_request_methods = %i[post]
OmniAuth.config.on_failure = proc { |env| SessionsController.action(:failure).call(env) }
