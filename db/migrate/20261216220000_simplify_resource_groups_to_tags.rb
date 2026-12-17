class SimplifyResourceGroupsToTags < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :resource_groups, name: "resource_groups_valid_type"
    remove_column :resource_groups, :group_type, :string
    remove_column :resource_groups, :learning_objective, :text

    remove_check_constraint :resource_group_memberships, name: "resource_group_memberships_nonnegative_position"
    remove_index :resource_group_memberships, name: "index_group_memberships_on_group_position_id"
    remove_column :resource_group_memberships, :role_label, :string
    remove_column :resource_group_memberships, :position, :integer
    remove_column :resource_group_memberships, :notes, :text
  end

  def down
    add_column :resource_groups, :group_type, :string, null: false, default: "application"
    add_column :resource_groups, :learning_objective, :text
    add_check_constraint :resource_groups, "group_type IN ('application', 'pipeline', 'blueprint')", name: "resource_groups_valid_type"

    add_column :resource_group_memberships, :role_label, :string, null: false, default: "Member"
    add_column :resource_group_memberships, :position, :integer, null: false, default: 0
    add_column :resource_group_memberships, :notes, :text
    add_index :resource_group_memberships, %i[resource_group_id position id], name: "index_group_memberships_on_group_position_id"
    add_check_constraint :resource_group_memberships, "position >= 0", name: "resource_group_memberships_nonnegative_position"
  end
end
