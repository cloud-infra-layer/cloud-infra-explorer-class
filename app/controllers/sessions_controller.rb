class SessionsController < ApplicationController
  skip_before_action :require_authentication, only: %i[new create failure]

  def new
    redirect_to root_path if user_signed_in?
  end

  def create
    auth = request.env["omniauth.auth"]
    if auth.blank?
      return redirect_to login_path, alert: "Authentication failed. Please try again."
    end

    user = User.from_omniauth(auth)
    workspace = user.workspaces.order(:id).first
    reset_session
    session[:user_id] = user.id
    session[:workspace_id] = workspace.id

    redirect_to root_path, notice: "Signed in as #{user.name}."
  rescue ArgumentError, ActiveRecord::RecordInvalid => error
    redirect_to login_path, alert: error.message
  end

  def destroy
    reset_session
    redirect_to login_path, notice: "Signed out."
  end

  def failure
    error_type = request.env["omniauth.error.type"]&.to_s || params[:message].to_s
    message = if %w[missing_client_id missing_client_secret].include?(error_type)
      "OAuth provider is not configured for this server process. Export the client ID and secret and restart the server."
    else
      "Sign in was cancelled or could not be verified."
    end
    redirect_to login_path, alert: message
  end
end
