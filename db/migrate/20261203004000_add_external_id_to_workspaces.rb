class AddExternalIdToWorkspaces < ActiveRecord::Migration[8.1]
  def up
    add_column :workspaces, :external_id, :string

    execute <<~SQL.squish
      UPDATE workspaces
      SET external_id = md5(random()::text || clock_timestamp()::text || id::text)
      WHERE external_id IS NULL
    SQL

    change_column_null :workspaces, :external_id, false
    add_index :workspaces, :external_id, unique: true
  end

  def down
    remove_index :workspaces, :external_id
    remove_column :workspaces, :external_id
  end
end
