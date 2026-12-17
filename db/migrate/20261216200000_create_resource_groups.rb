class CreateResourceGroups < ActiveRecord::Migration[8.1]
  def change
    create_table :resource_groups do |t|
      t.references :environment, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :group_type, null: false, default: "workload"
      t.text :summary
      t.text :learning_objective

      t.timestamps

      t.index %i[environment_id name], unique: true
      t.check_constraint "group_type IN ('workload', 'lesson')", name: "resource_groups_valid_type"
    end

    create_table :resource_group_memberships do |t|
      t.references :resource_group, null: false, foreign_key: { on_delete: :cascade }
      t.references :resource, null: false, foreign_key: { on_delete: :cascade }
      t.string :role_label, null: false
      t.integer :position, null: false, default: 0
      t.text :notes

      t.timestamps

      t.index %i[resource_group_id resource_id], unique: true, name: "index_group_memberships_on_group_and_resource"
      t.index %i[resource_group_id position id], name: "index_group_memberships_on_group_position_id"
      t.check_constraint "position >= 0", name: "resource_group_memberships_nonnegative_position"
    end
  end
end
