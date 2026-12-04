class ScansController < ApplicationController
  before_action :require_scan_access!

  def create
    environment = current_workspace.environments.live.find(params[:environment_id])
    types = params[:resource_types].nil? ? Scan::RESOURCE_TYPES : params[:resource_types]

    unless types.is_a?(Array) && types.any? && types.uniq == types &&
        types.all? { |type| Scan::RESOURCE_TYPES.include?(type) }
      return redirect_to dashboard_path(environment_id: environment.id), alert: "Select valid inventory resource types."
    end

    scan = begin
      environment.scans.create!(resource_types: types, started_at: Time.current)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      return redirect_to dashboard_path(environment_id: environment.id),
        alert: "A scan is already in progress for this account."
    end

    session[:pending_scan_id] = scan.id
    EnvironmentScanJob.perform_later(environment.id, scan.id, types, sync_costs: true, reconcile: true)

    redirect_to dashboard_path(environment_id: environment.id),
      notice: "Scan started for #{environment.name}. Results will appear shortly."
  end

  private

  def require_scan_access!
    return if ENV["ENABLE_MANUAL_SCANS"] == "true"

    head :not_found
  end
end
