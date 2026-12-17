class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :require_authentication

  helper_method :current_user, :current_workspace, :user_signed_in?, :current_environment,
    :multiple_live_environments?, :resource_pinned?, :resource_hidden?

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
    return Environment.none unless user_signed_in?

    @workspace_live_environments ||= current_workspace.environments.live.order(:name, :id)
  end

  def multiple_live_environments?
    return false unless user_signed_in?

    workspace_live_environments.size > 1
  end

  def current_environment
    @connected_environment ||= resolve_selected_environment(params[:environment_id])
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

  def sanitized_inventory_filters(selected_environment:, live_environments:)
    filters = {}
    env_id = params[:environment_id].presence
    if env_id && user_signed_in? && current_workspace.environments.live.exists?(id: env_id)
      filters[:environment_id] = env_id.to_i
    elsif selected_environment && !selected_environment.demo? && live_environments&.many?
      filters[:environment_id] = selected_environment.id
    end

    query = params[:q]
    filters[:q] = query.strip if query.is_a?(String) && query.strip.present?
    filters[:service] = params[:service] if Resource::SERVICES.include?(params[:service])

    region = params[:region].is_a?(String) ? params[:region].strip.presence : nil
    filters[:region] = region if region.present?

    visibility = params[:visibility].is_a?(String) ? params[:visibility].strip.presence : nil
    filters[:visibility] = visibility if visibility.present? && visibility != "all" && %w[all visible hidden].include?(visibility)

    filters[:pinned] = "1" if params[:pinned].to_s.in?(%w[1 true])
    filters[:health] = "at_risk" if params[:health].to_s.strip == "at_risk"
    raw_group_id = params[:group_id].to_s.strip
    if raw_group_id.match?(/\A\d+\z/)
      filters[:group_id] = raw_group_id.to_i
    elsif raw_group_id.match?(/\Ademo-\d+\z/)
      filters[:group_id] = raw_group_id
    end

    categories = (Array(params[:categories]) + (params[:category].present? ? [ params[:category] ] : []))
      .map(&:to_s).uniq.select { |key| Resource::CATEGORIES.key?(key) }
    if categories.size == 1
      filters[:category] = categories.first
    elsif categories.size > 1
      filters[:categories] = categories
    end

    filters
  end
end
