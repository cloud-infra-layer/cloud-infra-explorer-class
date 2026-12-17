class UpdateResourceGroupTypes < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :resource_groups, name: "resource_groups_valid_type"

    execute <<~SQL
      UPDATE resource_groups
      SET group_type = CASE group_type
        WHEN 'workload' THEN 'application'
        WHEN 'lesson' THEN 'blueprint'
        ELSE group_type
      END
    SQL

    change_column_default :resource_groups, :group_type, from: "workload", to: "application"
    add_check_constraint :resource_groups, "group_type IN ('application', 'pipeline', 'blueprint')", name: "resource_groups_valid_type"
  end

  def down
    remove_check_constraint :resource_groups, name: "resource_groups_valid_type"

    execute <<~SQL
      UPDATE resource_groups
      SET group_type = CASE group_type
        WHEN 'application' THEN 'workload'
        WHEN 'pipeline' THEN 'workload'
        WHEN 'blueprint' THEN 'lesson'
        ELSE group_type
      END
    SQL

    change_column_default :resource_groups, :group_type, from: "application", to: "workload"
    add_check_constraint :resource_groups, "group_type IN ('workload', 'lesson')", name: "resource_groups_valid_type"
  end
end
