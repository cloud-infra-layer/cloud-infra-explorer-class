class HardenCostSnapshotsAndRunningScans < ActiveRecord::Migration[8.1]
  def up
    # Preserve only the latest snapshot per (environment, period_start, granularity, service_code)
    # before tightening uniqueness to stop mid-month duplicates.
    execute <<~SQL
      DELETE FROM cost_snapshots a
      USING cost_snapshots b
      WHERE a.environment_id = b.environment_id
        AND a.period_start = b.period_start
        AND a.granularity = b.granularity
        AND a.service_code = b.service_code
        AND (
          a.period_end < b.period_end
          OR (a.period_end = b.period_end AND a.updated_at < b.updated_at)
          OR (a.period_end = b.period_end AND a.updated_at = b.updated_at AND a.id < b.id)
        );
    SQL

    remove_index :cost_snapshots, name: "index_cost_snapshots_on_environment_period_service"
    add_index :cost_snapshots,
      %i[environment_id period_start granularity service_code],
      unique: true,
      name: "index_cost_snapshots_on_environment_period_granularity_service"

    # Close any duplicate running scans defensively before adding partial unique constraint.
    execute <<~SQL
      UPDATE scans a
      SET status = 'failed',
          completed_at = COALESCE(a.completed_at, NOW()),
          error_details = '[{"resource_type":"connection","code":"superseded","message":"Superseded by an overlapping scan."}]'
      FROM scans b
      WHERE a.environment_id = b.environment_id
        AND a.status = 'running'
        AND b.status = 'running'
        AND a.id < b.id;
    SQL

    add_index :scans,
      :environment_id,
      unique: true,
      where: "status = 'running'",
      name: "index_scans_on_environment_running_unique"
  end

  def down
    remove_index :scans, name: "index_scans_on_environment_running_unique"
    remove_index :cost_snapshots, name: "index_cost_snapshots_on_environment_period_granularity_service"
    add_index :cost_snapshots,
      %i[environment_id period_start period_end granularity service_code],
      unique: true,
      name: "index_cost_snapshots_on_environment_period_service"
  end
end
