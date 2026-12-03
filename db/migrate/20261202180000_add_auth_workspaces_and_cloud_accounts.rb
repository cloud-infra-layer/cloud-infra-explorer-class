class AddAuthWorkspacesAndCloudAccounts < ActiveRecord::Migration[8.1]
  def change
    create_table :workspaces do |t|
      t.string :name, null: false
      t.timestamps
    end

    create_table :users do |t|
      t.string :email, null: false
      t.string :name, null: false
      t.string :avatar_url
      t.timestamps
    end
    add_index :users, "LOWER(email)", unique: true, name: "index_users_on_lower_email"

    create_table :user_identities do |t|
      t.references :user, null: false, foreign_key: true
      t.string :provider, null: false
      t.string :uid, null: false
      t.timestamps
    end
    add_index :user_identities, %i[provider uid], unique: true
    add_index :user_identities, %i[user_id provider], unique: true

    create_table :workspace_memberships do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :role, null: false, default: "member"
      t.timestamps
    end
    add_index :workspace_memberships, %i[workspace_id user_id], unique: true

    change_table :environments, bulk: true do |t|
      t.references :workspace, null: true, foreign_key: true
      t.boolean :demo, null: false, default: false
      t.string :aws_account_id
      t.string :role_arn
      t.string :external_id
      t.jsonb :enabled_regions, null: false, default: []
      t.datetime :last_cost_synced_at
      t.string :connection_status, null: false, default: "unverified"
      t.string :last_connection_error
    end

    add_index :environments, :demo
    add_index :environments, %i[workspace_id aws_account_id], unique: true,
      where: "aws_account_id IS NOT NULL AND demo = false",
      name: "index_environments_on_workspace_and_aws_account"

    remove_index :resources, name: "index_resources_on_ec2_identity"
    add_index :resources, %i[environment_id provider service region resource_id],
      unique: true,
      where: "service IN ('ec2', 'rds', 'bedrock')",
      nulls_not_distinct: true,
      name: "index_resources_on_regional_identity"
  end
end
