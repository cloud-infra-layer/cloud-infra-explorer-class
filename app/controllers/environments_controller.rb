class EnvironmentsController < ApplicationController
  before_action :set_environment, only: %i[edit update destroy]

  def index
    @environments = workspace_live_environments.to_a
    @scan_enabled = ENV["ENABLE_MANUAL_SCANS"] == "true"
  end

  def new
    @environment = current_workspace.environments.build(
      provider: "aws",
      region: "us-east-1",
      enabled_regions: %w[us-east-1]
    )
    @environment.external_id = current_workspace.external_id
    load_onboarding_context
  end

  def create
    @environment = current_workspace.environments.build(
      environment_params.merge(
        provider: "aws",
        demo: false,
        region: "us-east-1",
        enabled_regions: %w[us-east-1]
      )
    )

    if @environment.role_arn.blank?
      @environment.errors.add(:role_arn, "is required to connect a live account")
      load_onboarding_context
      return render(:new, status: :unprocessable_entity)
    end

    unless @environment.valid?
      load_onboarding_context
      return render(:new, status: :unprocessable_entity)
    end

    verification = CloudProvider::AwsCredentials.new.verify(
      role_arn: @environment.role_arn,
      external_id: @environment.external_id,
      region: "us-east-1"
    )

    unless verification[:ok]
      @environment.errors.add(:base, verification[:message])
      load_onboarding_context
      return render(:new, status: :unprocessable_entity)
    end

    detected_regions = Array(verification[:enabled_regions]).presence || %w[us-east-1]
    @environment.aws_account_id = verification[:aws_account_id]
    @environment.enabled_regions = detected_regions
    @environment.region = detected_regions.first
    @environment.connection_status = "connected"
    @environment.last_connection_error = nil
    @environment.save!

    enqueue_initial_scan(@environment)

    redirect_to dashboard_path(environment_id: @environment.id),
      notice: "Connected account #{@environment.aws_account_id} (#{@environment.name})."
  end

  def edit
    load_onboarding_context
  end

  def update
    @environment.assign_attributes(environment_params)

    if @environment.role_arn.blank?
      @environment.errors.add(:role_arn, "is required")
      load_onboarding_context
      return render(:edit, status: :unprocessable_entity)
    end

    if @environment.save
      redirect_to environments_path, notice: "Updated #{@environment.name}."
    else
      load_onboarding_context
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    name = @environment.name
    Environment.transaction do
      Resource.where(environment_id: @environment.id).delete_all
      Scan.where(environment_id: @environment.id).delete_all
      CostSnapshot.where(environment_id: @environment.id).delete_all
      @environment.destroy!
    end
    redirect_to environments_path, notice: "Disconnected #{name}."
  end

  private

  def set_environment
    @environment = current_workspace.environments.live.find(params[:id])
  end

  def environment_params
    permitted = params.require(:environment).permit(:name, :role_arn, :external_id)
    {
      name: permitted[:name],
      role_arn: permitted[:role_arn],
      external_id: permitted[:external_id].presence || @environment&.external_id || current_workspace.external_id
    }
  end

  def enqueue_initial_scan(environment)
    return unless ENV["ENABLE_MANUAL_SCANS"] == "true"
    return if environment.scans.where(status: "running").exists?

    scan = environment.scans.create!(resource_types: Scan::RESOURCE_TYPES, started_at: Time.current)
    session[:pending_scan_id] = scan.id
    EnvironmentScanJob.perform_later(environment.id, scan.id, Scan::RESOURCE_TYPES, sync_costs: true, reconcile: true)
  end

  def load_onboarding_context
    @trusted_principal_arn = ENV["AWS_APP_PRINCIPAL_ARN"].presence ||
      "arn:aws:iam::<APP_ACCOUNT_ID>:user/cloud-infra-explorer"
    @trusted_account_id = @trusted_principal_arn[/arn:aws(?:-[a-z]+)?:iam::(\d{12}):/, 1]
    @read_only_policy_json = Rails.root.join("config/aws/read-only-policy.json").read.strip
  end
end
