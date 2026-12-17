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

    @environment_groups = if @demo_mode
      DemoGroupStore.new(environment: @connected_environment, session: session).all
    elsif @connected_environment
      @connected_environment.resource_groups.order(:name, :id).to_a
    else
      []
    end
    @group_member_counts = if @demo_mode
      @environment_groups.to_h { |group| [ group.id.to_s, group.resource_ids.size ] }
    elsif @environment_groups.any?
      ResourceGroupMembership.where(resource_group_id: @environment_groups.map(&:id))
        .group(:resource_group_id).count.transform_keys(&:to_s)
    else
      {}
    end
    @selected_group = if params[:group_id].present?
      raise ActiveRecord::RecordNotFound unless @connected_environment

      if @demo_mode
        DemoGroupStore.new(environment: @connected_environment, session: session).find(params[:group_id])
      else
        @connected_environment.resource_groups.find(params[:group_id])
      end
    end

    base_scope = @connected_environment ? @connected_environment.resources.where(provider: "aws") : Resource.none
    @available_regions = base_scope.where.not(region: [ nil, "" ]).distinct.order(:region).pluck(:region)
    @listing_filters = listing_filters

    @resources, @health_by_resource_id = FilteredResourcesQuery.new(
      environment: @connected_environment,
      service: @service,
      categories: @selected_categories,
      region: @selected_region,
      group_resource_ids: @selected_group&.resource_ids,
      query: @query,
      visibility: @visibility,
      pinned_only: @pinned_only,
      health: @selected_health,
      demo_mode: @demo_mode,
      demo_pinned_ids: demo_pinned_ids,
      demo_hidden_ids: demo_hidden_ids
    ).call
    @group_cost_summary = ResourceGroup.member_cost_summary(@resources) if @selected_group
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
    sanitized_inventory_filters(selected_environment: @connected_environment, live_environments: @live_environments)
  end
end
