class ResourceGroupsController < ApplicationController
  before_action :set_editable_group, only: %i[edit update destroy]

  def new
    @environment = resolve_target_live_environment
    return redirect_to(environments_path, alert: "Connect an AWS account before creating resource groups.") unless @environment

    @resource_group = @environment.resource_groups.build
    load_group_resources
  end

  def create
    @environment = resolve_target_live_environment(params.dig(:resource_group, :environment_id))
    return redirect_to(environments_path, alert: "Connect an AWS account before creating resource groups.") unless @environment

    @resource_group = @environment.resource_groups.build(resource_group_params)
    member_ids = requested_resource_ids

    if @resource_group.valid?
      ActiveRecord::Base.transaction do
        @resource_group.save!
        @resource_group.resource_ids = member_ids unless member_ids.nil?
      end
      redirect_to resources_path(environment_id: @environment.id, group_id: @resource_group.id),
        notice: "Created group #{@resource_group.name}."
    else
      load_group_resources(selected_ids: member_ids)
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @environment = @resource_group.environment
    load_group_resources
  end

  def update
    @environment = @resource_group.environment
    member_ids = requested_resource_ids
    @resource_group.assign_attributes(resource_group_params)

    if @resource_group.valid?
      ActiveRecord::Base.transaction do
        @resource_group.save!
        @resource_group.resource_ids = member_ids unless member_ids.nil?
      end
      redirect_to resources_path(environment_id: @environment.id, group_id: @resource_group.id),
        notice: "Updated group #{@resource_group.name}."
    else
      load_group_resources(selected_ids: member_ids)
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

  def load_group_resources(selected_ids: nil)
    @available_resources = @environment.resources.where(provider: "aws").order(:name, :resource_id).to_a
    @selected_resource_ids = selected_ids.nil? ? @resource_group.resource_ids : selected_ids
  end

  def requested_resource_ids
    return nil unless params[:resource_group]&.key?(:resource_ids)

    raw_ids = Array(params.dig(:resource_group, :resource_ids)).reject(&:blank?).map(&:to_i).uniq
    return [] if raw_ids.empty?

    allowed_ids = @environment.resources.where(provider: "aws", id: raw_ids).pluck(:id)
    raise ActiveRecord::RecordNotFound if allowed_ids.size != raw_ids.size

    allowed_ids
  end
end
