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
        external_id: current_workspace.external_id,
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

    unless verify_role_connection(@environment)
      load_onboarding_context
      return render(:new, status: :unprocessable_entity)
    end

    @environment.save!
    enqueue_initial_scan(@environment)

    redirect_to dashboard_path(environment_id: @environment.id),
      notice: "Connected account #{@environment.aws_account_id} (#{@environment.name})."
  end

  def edit
    load_onboarding_context
  end

  def update
    previous_role_arn = @environment.role_arn.to_s.strip
    existing_account_id = @environment.aws_account_id

    @environment.assign_attributes(environment_params)
    @environment.external_id = @environment.external_id.presence || current_workspace.external_id

    if @environment.role_arn.blank?
      @environment.errors.add(:role_arn, "is required")
      load_onboarding_context
      return render(:edit, status: :unprocessable_entity)
    end

    role_changed = @environment.role_arn.to_s.strip != previous_role_arn
    if role_changed
      unless @environment.valid?
        load_onboarding_context
        return render(:edit, status: :unprocessable_entity)
      end

      unless verify_role_connection(@environment, expected_account_id: existing_account_id)
        load_onboarding_context
        return render(:edit, status: :unprocessable_entity)
      end
    end

    if @environment.save
      enqueue_initial_scan(@environment) if role_changed
      redirect_to environments_path, notice: "Updated #{@environment.name}."
    else
      load_onboarding_context
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    name = @environment.name
    Environment.transaction do
      group_ids = ResourceGroup.where(environment_id: @environment.id).select(:id)
      ResourceGroupMembership.where(resource_group_id: group_ids).delete_all
      ResourceGroup.where(environment_id: @environment.id).delete_all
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
    params.require(:environment).permit(:name, :role_arn)
  end

  def verify_role_connection(environment, expected_account_id: nil)
    sts_region = ENV["AWS_REGION"].to_s.strip
    sts_region = "us-east-1" if sts_region.empty?

    verification = CloudProvider::AwsCredentials.new.verify(
      role_arn: environment.role_arn,
      external_id: environment.external_id,
      region: sts_region
    )

    unless verification[:ok]
      environment.errors.add(:base, verification[:message])
      return false
    end

    if expected_account_id.present? && verification[:aws_account_id] != expected_account_id
      environment.errors.add(
        :role_arn,
        "belongs to AWS account #{verification[:aws_account_id]}, which differs from #{expected_account_id}. Disconnect and connect the new account separately."
      )
      return false
    end

    detected_regions = Array(verification[:enabled_regions]).presence || %w[us-east-1]
    environment.aws_account_id = verification[:aws_account_id]
    environment.enabled_regions = detected_regions
    environment.region = detected_regions.first
    environment.connection_status = "connected"
    environment.last_connection_error = nil
    true
  end

  def enqueue_initial_scan(environment)
    return unless ENV["ENABLE_MANUAL_SCANS"] == "true"

    scan = environment.scans.create!(resource_types: Scan::RESOURCE_TYPES, started_at: Time.current)
    session[:pending_scan_id] = scan.id
    EnvironmentScanJob.perform_later(environment.id, scan.id, Scan::RESOURCE_TYPES, sync_costs: true, reconcile: true)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    nil
  end

  def load_onboarding_context
    @trusted_principal_arn = ENV["AWS_APP_PRINCIPAL_ARN"].presence ||
      "arn:aws:iam::<APP_ACCOUNT_ID>:user/cloud-infra-explorer-app"
    @trusted_account_id = @trusted_principal_arn[/arn:aws(?:-[a-z]+)?:iam::(\d{12}):/, 1]
    @read_only_policy_json = Rails.root.join("config/aws/read-only-policy.json").read.strip
    @sandbox_demo_role_arn = ENV["SANDBOX_DEMO_ROLE_ARN"].to_s.strip.presence
  end
end
