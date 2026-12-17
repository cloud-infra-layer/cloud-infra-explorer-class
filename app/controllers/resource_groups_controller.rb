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
    if @resource_group.save
      redirect_to resources_path(environment_id: @environment.id, group_id: @resource_group.id),
        notice: "Created group #{@resource_group.name}."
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
end
