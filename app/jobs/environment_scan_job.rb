class EnvironmentScanJob < ApplicationJob
  queue_as :default

  def perform(environment_id, scan_id, resource_types, sync_costs: true, reconcile: true)
    environment = Environment.live.find_by(id: environment_id)
    scan = Scan.find_by(id: scan_id, environment_id: environment_id)
    return unless environment && scan

    ScanCoordinator.new(environment: environment, existing_scan: scan).call(
      resource_types: resource_types,
      sync_costs: sync_costs,
      reconcile: reconcile
    )
  end
end
