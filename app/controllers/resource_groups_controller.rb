class ResourceGroupsController < ApplicationController
  skip_before_action :require_authentication, only: :show

  before_action :set_editable_group, only: %i[edit update destroy add_member remove_member]

  def show
    @resource_group = find_readable_group(params[:id])
    @environment = @resource_group.environment
    @can_edit = user_signed_in? && !@environment.demo?
    @memberships = @resource_group.resource_group_memberships.includes(:resource).order(:position, :id).to_a
    member_resources = @memberships.map(&:resource)

    @health_report = HealthEvaluator.new(
      environment: @environment,
      resources: member_resources,
      include_account_signals: false
    ).call
    @cost_summary = ResourceGroup.member_cost_summary(member_resources)
    @back_query = (!@environment.demo? && (params[:environment_id].present? || multiple_live_environments?)) ? { environment_id: @environment.id } : {}

    if @can_edit
      assigned_ids = member_resources.map(&:id)
      @available_resources = @environment.resources.where.not(id: assigned_ids).order(:name, :id)
    end
  end

  def new
    @environment = resolve_target_live_environment
    return redirect_to(environments_path, alert: "Connect an AWS account before creating custom stacks.") unless @environment

    @resource_group = @environment.resource_groups.build(group_type: "application")
  end

  def create
    @environment = resolve_target_live_environment(params.dig(:resource_group, :environment_id))
    return redirect_to(environments_path, alert: "Connect an AWS account before creating custom groups.") unless @environment

    @resource_group = @environment.resource_groups.build(resource_group_params)
    if @resource_group.save
      redirect_to resource_group_path(@resource_group), notice: "Created group #{@resource_group.name}."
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
      redirect_to resource_group_path(@resource_group), notice: "Updated group #{@resource_group.name}."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    env_id = @resource_group.environment_id
    name = @resource_group.name
    @resource_group.destroy!
    redirect_to dashboard_path(environment_id: env_id), notice: "Deleted group #{name}."
  end

  def add_member
    resource = @resource_group.environment.resources.find(member_params[:resource_id])
    next_position = (@resource_group.resource_group_memberships.maximum(:position) || -1) + 1
    membership = @resource_group.resource_group_memberships.build(
      resource: resource,
      role_label: member_params[:role_label],
      notes: member_params[:notes],
      position: next_position
    )

    if membership.save
      redirect_to resource_group_path(@resource_group), notice: "Added #{resource.name} to #{@resource_group.name}."
    else
      redirect_to resource_group_path(@resource_group), alert: membership.errors.full_messages.to_sentence
    end
  end

  def remove_member
    membership = @resource_group.resource_group_memberships.find(params[:membership_id])
    resource_name = membership.resource.name
    membership.destroy!
    redirect_to resource_group_path(@resource_group), notice: "Removed #{resource_name} from #{@resource_group.name}."
  end

  private

  def find_readable_group(id)
    if user_signed_in? && workspace_live_environments.any?
      ResourceGroup.joins(:environment)
        .where(environments: { workspace_id: current_workspace.id, demo: false })
        .find(id)
    else
      ResourceGroup.joins(:environment)
        .where(environments: { demo: true })
        .find(id)
    end
  end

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
    params.require(:resource_group).permit(:name, :group_type, :summary, :learning_objective)
  end

  def member_params
    params.require(:membership).permit(:resource_id, :role_label, :notes)
  end
end
