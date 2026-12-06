class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :require_authentication

  helper_method :current_user, :current_workspace, :user_signed_in?, :current_environment,
    :multiple_live_environments?, :resource_pinned?, :resource_hidden?,
    :personalization_enabled?, :sidebar_pinned_resources

  private

  def current_user
    return @current_user if defined?(@current_user)

    @current_user = session[:user_id].present? ? User.find_by(id: session[:user_id]) : nil
  end

  def current_workspace
    return @current_workspace if defined?(@current_workspace)
    return @current_workspace = nil unless current_user

    @current_workspace = current_user.workspaces.find_by(id: session[:workspace_id]) ||
      current_user.workspaces.order(:id).first
  end

  def user_signed_in?
    current_user.present? && current_workspace.present?
  end

  def require_authentication
    return if user_signed_in?

    respond_to do |format|
      format.html { redirect_to login_path, alert: "Sign in to access your workspace." }
      format.any { head :unauthorized }
    end
  end

  def workspace_live_environments
    @workspace_live_environments ||= current_workspace.environments.live.order(:name, :id)
  end

  def multiple_live_environments?
    return false unless user_signed_in?

    workspace_live_environments.size > 1
  end

  def current_environment
    return nil unless user_signed_in?

    @connected_environment ||= resolve_selected_environment(params[:environment_id])
  end

  def personalization_enabled?
    ENV["ENABLE_RESOURCE_PERSONALIZATION"] == "true"
  end

  def sidebar_pinned_resources
    return [] unless user_signed_in? && personalization_enabled?

    environment = current_environment
    return [] unless environment

    scope = environment.resources.where(provider: "aws")
    scope = if environment.demo?
      exclude_demo_hidden(scope.where(id: demo_pinned_ids))
    else
      scope.visible.where(pinned: true)
    end
    scope.order(:name, :id).to_a
  end

  def demo_pinned_ids
    Array(session[:demo_pinned_ids]).map(&:to_i).uniq
  end

  def demo_hidden_ids
    Array(session[:demo_hidden_ids]).map(&:to_i).uniq
  end

  def resource_pinned?(resource)
    resource.environment&.demo? ? demo_pinned_ids.include?(resource.id) : resource.pinned?
  end

  def resource_hidden?(resource)
    resource.environment&.demo? ? demo_hidden_ids.include?(resource.id) : resource.hidden?
  end

  def exclude_demo_hidden(scope)
    hidden_ids = demo_hidden_ids
    hidden_ids.any? ? scope.where.not(id: hidden_ids) : scope
  end

  def resolve_selected_environment(requested_id = params[:environment_id])
    live = workspace_live_environments.to_a
    if live.any?
      return live.find { |env| env.id.to_s == requested_id.to_s } || live.first
    end

    Environment.demo.order(:id).first
  end
end
