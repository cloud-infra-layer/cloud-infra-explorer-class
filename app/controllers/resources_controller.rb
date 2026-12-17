class ResourcesController < ApplicationController
  skip_before_action :require_authentication, only: %i[index pin unpin hide restore]

  VISIBILITIES = %w[all visible hidden].freeze
  HEALTH_FILTERS = %w[all at_risk].freeze

  before_action :require_personalization_access!, only: %i[pin unpin hide restore]

  def index
    service = params[:service]
    raise ActionController::RoutingError, "Not Found" if service.present? && !Resource::SERVICES.include?(service)

    query = params[:q]
    return head :bad_request unless query.nil? || query.is_a?(String)

    visibility_param = params[:visibility]
    return head :bad_request unless visibility_param.nil? || visibility_param.is_a?(String)

    @visibility = visibility_param.to_s.strip.presence || "all"
    return head :bad_request unless VISIBILITIES.include?(@visibility)

    @live_environments = workspace_live_environments.to_a
    @connected_environment = resolve_selected_environment(params[:environment_id])
    @demo_mode = @connected_environment&.demo? == true

    @query = query.to_s.strip
    @service = service
    @selected_categories = selected_categories
    @category_filter_active = category_filter_active?
    @selected_region = params[:region].is_a?(String) ? params[:region].strip.presence : nil
    @selected_health = params[:health].to_s.strip.presence
    @selected_health = "all" unless HEALTH_FILTERS.include?(@selected_health)
    @pinned_only = params[:pinned].to_s.in?(%w[1 true])
    @personalization_enabled = personalization_enabled?
    @page_title = "Inventory"

    base_scope = @connected_environment ? @connected_environment.resources.where(provider: "aws") : Resource.none
    @available_regions = base_scope.where.not(region: [ nil, "" ]).distinct.order(:region).pluck(:region)
    @listing_filters = listing_filters

    @resources = base_scope
    if @service.present?
      @resources = @resources.where(service: @service)
    else
      services = @selected_categories.flat_map { |key| Resource.services_for_category(key) }
      @resources = @resources.where(service: services)
    end

    @resources = @resources.where(region: @selected_region) if @selected_region.present?
    if @demo_mode
      pinned_ids = demo_pinned_ids
      hidden_ids = demo_hidden_ids
      @resources = exclude_demo_hidden(@resources) if @visibility == "visible"
      @resources = (hidden_ids.any? ? @resources.where(id: hidden_ids) : @resources.none) if @visibility == "hidden"
      @resources = (pinned_ids.any? ? @resources.where(id: pinned_ids) : @resources.none) if @pinned_only
      @resources = @resources.includes(:environment).search(@query).to_a.sort_by do |resource|
        [ pinned_ids.include?(resource.id) ? 0 : 1, resource.name.to_s.downcase, resource.resource_id.to_s ]
      end
    else
      @resources = @resources.visible if @visibility == "visible"
      @resources = @resources.hidden if @visibility == "hidden"
      @resources = @resources.where(pinned: true) if @pinned_only
      @resources = @resources.includes(:environment).search(@query).pinned_first
    end

    @resources = @resources.to_a
    @health_by_resource_id = HealthEvaluator.evaluate_resources(@resources)
    if @selected_health == "at_risk"
      @resources = @resources.select { |resource| @health_by_resource_id.dig(resource.id, :severity) != "healthy" }
    end
  end

  PERSONALIZATION_NOTICES = {
    [ :pinned, true ] => {
      live: "Resource pinned for the team.",
      session: "Resource pinned for this session."
    },
    [ :pinned, false ] => {
      live: "Resource unpinned for the team.",
      session: "Resource unpinned for this session."
    },
    [ :hidden, true ] => {
      live: "Resource hidden from the team's visible inventory.",
      session: "Resource hidden from your current session."
    },
    [ :hidden, false ] => {
      live: "Resource restored to the team's visible inventory.",
      session: "Resource restored to your current session."
    }
  }.freeze

  def pin
    update_personalization(:pinned, true)
  end

  def unpin
    update_personalization(:pinned, false)
  end

  def hide
    update_personalization(:hidden, true)
  end

  def restore
    update_personalization(:hidden, false)
  end

  private

  def personalization_enabled?
    ENV["ENABLE_RESOURCE_PERSONALIZATION"] == "true"
  end

  def require_personalization_access!
    return if personalization_enabled?

    head :not_found
  end

  def update_personalization(attribute, value)
    live_resource = if user_signed_in?
      Resource.joins(:environment)
        .where(environments: { workspace_id: current_workspace.id, demo: false })
        .find_by(id: params[:id])
    end

    notices = PERSONALIZATION_NOTICES.fetch([ attribute, value ])
    notice = if live_resource
      # Only the action's one field is writable; request attributes are never assigned.
      live_resource.update!(attribute => value)
      notices.fetch(:live)
    elsif workspace_live_environments.empty? &&
        (demo_resource = Resource.joins(:environment).where(environments: { demo: true }).find_by(id: params[:id]))
      update_demo_session_personalization(demo_resource.id, attribute, value, notices.fetch(:session))
    else
      raise ActiveRecord::RecordNotFound
    end

    redirect_to resources_path(listing_filters), status: :see_other, notice: notice
  end

  def update_demo_session_personalization(resource_id, attribute, value, notice)
    key = attribute == :pinned ? :demo_pinned_ids : :demo_hidden_ids
    ids = Array(session[key]).map(&:to_i)
    value ? ids |= [ resource_id ] : ids.delete(resource_id)
    session[key] = ids
    notice
  end

  def selected_categories
    requested = requested_categories
    return Resource::CATEGORIES.keys if requested.empty?

    invalid = requested - Resource::CATEGORIES.keys
    raise ActionController::RoutingError, "Not Found" if invalid.any?

    requested
  end

  def requested_categories
    values = []
    values.concat(Array(params[:categories]))
    values << params[:category] if params[:category].present?
    values.map(&:to_s).uniq
  end

  def category_filter_active?
    requested_categories.any?
  end

  def listing_filters
    filters = {}
    env_id = params[:environment_id].presence
    if env_id && user_signed_in? && current_workspace.environments.live.exists?(id: env_id)
      filters[:environment_id] = env_id.to_i
    elsif @connected_environment && !@connected_environment.demo? && @live_environments&.many?
      filters[:environment_id] = @connected_environment.id
    end

    query = params[:q]
    filters[:q] = query.strip if query.is_a?(String) && query.strip.present?
    filters[:service] = params[:service] if Resource::SERVICES.include?(params[:service])

    region = params[:region].is_a?(String) ? params[:region].strip.presence : nil
    filters[:region] = region if region.present?

    visibility = params[:visibility].is_a?(String) ? params[:visibility].strip.presence : nil
    filters[:visibility] = visibility if visibility.present? && visibility != "all" && VISIBILITIES.include?(visibility)

    filters[:pinned] = "1" if params[:pinned].to_s.in?(%w[1 true])
    filters[:health] = "at_risk" if params[:health].to_s.strip == "at_risk"

    categories = requested_categories.select { |key| Resource::CATEGORIES.key?(key) }
    if categories.any?
      if categories.size == 1
        filters[:category] = categories.first
      else
        filters[:categories] = categories
      end
    end

    filters
  end
end
