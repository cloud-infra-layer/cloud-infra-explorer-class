class FilteredResourcesQuery
  def initialize(
    environment:,
    service: nil,
    categories: Resource::CATEGORIES.keys,
    region: nil,
    group_id: nil,
    group_resource_ids: nil,
    query: nil,
    visibility: "all",
    pinned_only: false,
    health: "all",
    demo_mode: false,
    demo_pinned_ids: [],
    demo_hidden_ids: []
  )
    @environment = environment
    @service = service
    @categories = Array(categories)
    @region = region
    @group_id = group_id
    @group_resource_ids = group_resource_ids
    @query = query
    @visibility = visibility
    @pinned_only = pinned_only
    @health = health
    @demo_mode = demo_mode
    @demo_pinned_ids = Array(demo_pinned_ids)
    @demo_hidden_ids = Array(demo_hidden_ids)
  end

  def call
    return [ [], {} ] unless @environment

    scope = @environment.resources.where(provider: "aws")
    if !@group_resource_ids.nil?
      scope = scope.where(id: @group_resource_ids)
    elsif @group_id.present?
      scope = scope.joins(:resource_group_memberships)
        .where(resource_group_memberships: { resource_group_id: @group_id })
    end

    if @service.present?
      scope = scope.where(service: @service)
    else
      services = @categories.flat_map { |key| Resource.services_for_category(key) }
      scope = scope.where(service: services)
    end

    scope = scope.where(region: @region) if @region.present?

    if @demo_mode
      scope = scope.where.not(id: @demo_hidden_ids) if @visibility == "visible" && @demo_hidden_ids.any?
      scope = (@demo_hidden_ids.any? ? scope.where(id: @demo_hidden_ids) : scope.none) if @visibility == "hidden"
      scope = (@demo_pinned_ids.any? ? scope.where(id: @demo_pinned_ids) : scope.none) if @pinned_only
      resources = scope.includes(:environment).search(@query).to_a.sort_by do |resource|
        [ @demo_pinned_ids.include?(resource.id) ? 0 : 1, resource.name.to_s.downcase, resource.resource_id.to_s ]
      end
    else
      scope = scope.visible if @visibility == "visible"
      scope = scope.hidden if @visibility == "hidden"
      scope = scope.where(pinned: true) if @pinned_only
      resources = scope.includes(:environment).search(@query).pinned_first.to_a
    end

    health_by_resource_id = HealthEvaluator.evaluate_resources(resources)
    if @health == "at_risk"
      resources = resources.select { |resource| health_by_resource_id.dig(resource.id, :severity) != "healthy" }
    end

    [ resources, health_by_resource_id ]
  end
end
