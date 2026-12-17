class ResourceGroupsController < ApplicationController
  skip_before_action :require_authentication, only: %i[new create edit update destroy]
  before_action :resolve_group_context, only: %i[new create edit update destroy]
  before_action :set_editable_group, only: %i[edit update destroy]

  def new
    return handle_missing_environment unless @environment

    @resource_group = @demo_mode ? @demo_store.build : @environment.resource_groups.build
    load_group_resources
  end

  def create
    return handle_missing_environment(environment_param: params.dig(:resource_group, :environment_id)) unless @environment

    member_ids = requested_resource_ids
    attrs = resource_group_params

    if @demo_mode
      validate_demo_environment_param!(params.dig(:resource_group, :environment_id))
      created, @resource_group = @demo_store.create(
        name: attrs[:name],
        summary: attrs[:summary],
        resource_ids: member_ids || []
      )
      if created
        redirect_to resources_path(group_id: @resource_group.id),
          notice: "Created group #{@resource_group.name} for this session."
      else
        load_group_resources(selected_ids: member_ids)
        render :new, status: :unprocessable_entity
      end
    else
      @resource_group = @environment.resource_groups.build(attrs)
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
  end

  def edit
    load_group_resources
  end

  def update
    member_ids = requested_resource_ids
    attrs = resource_group_params

    if @demo_mode
      if @demo_store.update(@resource_group, name: attrs[:name], summary: attrs[:summary], resource_ids: member_ids)
        redirect_to resources_path(group_id: @resource_group.id),
          notice: "Updated group #{@resource_group.name} for this session."
      else
        load_group_resources(selected_ids: member_ids)
        render :edit, status: :unprocessable_entity
      end
    else
      @resource_group.assign_attributes(attrs)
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
  end

  def destroy
    name = @resource_group.name
    if @demo_mode
      @demo_store.destroy(@resource_group)
      redirect_to resources_path, notice: "Deleted group #{name} for this session."
    else
      env_id = @resource_group.environment_id
      @resource_group.destroy!
      redirect_to resources_path(environment_id: env_id), notice: "Deleted group #{name}."
    end
  end

  private

  def resolve_group_context
    live_envs = workspace_live_environments
    @demo_mode = live_envs.empty?
    if @demo_mode
      @environment = Environment.demo.order(:id).first
      @demo_store = DemoGroupStore.new(environment: @environment, session: session) if @environment
    else
      requested_id = params[:environment_id] || params.dig(:resource_group, :environment_id)
      @environment = requested_id.present? ? live_envs.find(requested_id) : live_envs.order(:name, :id).first
    end
  end

  def handle_missing_environment(environment_param: params[:environment_id])
    if !user_signed_in?
      require_authentication
    elsif environment_param.present?
      raise ActiveRecord::RecordNotFound
    else
      redirect_to environments_path, alert: "Connect an AWS account before creating resource groups."
    end
  end

  def validate_demo_environment_param!(requested_id)
    return if requested_id.blank? || requested_id.to_s == @environment.id.to_s

    raise ActiveRecord::RecordNotFound
  end

  def set_editable_group
    if @demo_mode
      raise ActiveRecord::RecordNotFound unless @demo_store

      @resource_group = @demo_store.find(params[:id])
    else
      @resource_group = ResourceGroup.joins(:environment)
        .where(environments: { workspace_id: current_workspace.id, demo: false })
        .find(params[:id])
      @environment = @resource_group.environment
    end
  end

  def resource_group_params
    params.require(:resource_group).permit(:name, :summary)
  end

  def load_group_resources(selected_ids: nil)
    @available_resources = @environment.resources.where(provider: "aws").order(:name, :resource_id).to_a
    current_ids = @resource_group.resource_ids.map(&:to_i)
    @selected_resource_ids = selected_ids.nil? ? current_ids : selected_ids.map(&:to_i)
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
