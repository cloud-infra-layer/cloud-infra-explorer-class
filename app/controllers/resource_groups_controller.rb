class ResourceGroupsController < ApplicationController
  before_action :set_editable_group, only: %i[edit update destroy]

  def new
    @environment = resolve_target_live_environment
    return redirect_to(environments_path, alert: "Connect an AWS account before creating resource groups.") unless @environment

    @resource_group = @environment.resource_groups.build
  end

  def create
    @environment = resolve_target_live_environment(params.dig(:resource_group, :environment_id))
    return redirect_to(environments_path, alert: "Connect an AWS account before creating resource groups.") unless @environment

    @resource_group = @environment.resource_groups.build(resource_group_params)
    save_filtered = params[:save_filtered_resources] == "1"
    matching_resources = save_filtered ? matching_filtered_resources(@environment) : []

    if @resource_group.valid?
      ActiveRecord::Base.transaction do
        @resource_group.save!
        matching_resources.each do |resource|
          @resource_group.resource_group_memberships.find_or_create_by!(resource: resource)
        end
      end
      notice = if save_filtered
        "Created group #{@resource_group.name} with #{helpers.pluralize(matching_resources.size, 'resource')}."
      else
        "Created group #{@resource_group.name}."
      end
      redirect_to resources_path(environment_id: @environment.id, group_id: @resource_group.id), notice: notice
    elsif save_filtered
      filters = sanitized_inventory_filters(selected_environment: @environment, live_environments: workspace_live_environments.to_a)
      redirect_to resources_path(filters), alert: @resource_group.errors.full_messages.to_sentence
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @environment = @resource_group.environment
  end

  def update
    @environment = @resource_group.environment
    if @resource_group.update(resource_group_params)
      redirect_to resources_path(environment_id: @environment.id, group_id: @resource_group.id),
        notice: "Updated group #{@resource_group.name}."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    env_id = @resource_group.environment_id
    name = @resource_group.name
    @resource_group.destroy!
    redirect_to resources_path(environment_id: env_id), notice: "Deleted group #{name}."
  end

  private

  def set_editable_group
    @resource_group = ResourceGroup.joins(:environment)
      .where(environments: { workspace_id: current_workspace.id, demo: false })
      .find(params[:id])
  end

  def resolve_target_live_environment(requested_id = params[:environment_id])
    scope = current_workspace.environments.live
    return scope.find(requested_id) if requested_id.present?

    scope.order(:name, :id).first
  end

  def resource_group_params
    params.require(:resource_group).permit(:name, :summary)
  end

  def matching_filtered_resources(environment)
    filters = sanitized_inventory_filters(
      selected_environment: environment,
      live_environments: workspace_live_environments.to_a
    )
    categories = if filters[:categories].present?
      filters[:categories]
    elsif filters[:category].present?
      [ filters[:category] ]
    else
      Resource::CATEGORIES.keys
    end
    scoped_group_id = filters[:group_id].present? ? environment.resource_groups.find_by(id: filters[:group_id])&.id : nil

    resources, = FilteredResourcesQuery.new(
      environment: environment,
      service: filters[:service],
      categories: categories,
      region: filters[:region],
      group_id: scoped_group_id,
      query: filters[:q],
      visibility: filters[:visibility] || "all",
      pinned_only: filters[:pinned] == "1",
      health: filters[:health] || "all"
    ).call
    resources
  end
end
