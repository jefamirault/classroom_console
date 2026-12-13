class CreateDemoCopies < ActiveRecord::Migration[7.0]
  def change
    create_table :demo_copies do |t|
      t.string :token, null: false
      t.string :schema_name, null: false
      t.string :scenario, null: false
      t.string :status, null: false, default: 'pending'
      t.bigint :schema_version, null: false
      t.string :ip_digest
      t.datetime :last_used_at, null: false
      t.datetime :last_simulated_at
      t.datetime :built_at
      t.timestamps
    end
    add_index :demo_copies, :token, unique: true
    add_index :demo_copies, :schema_name, unique: true
    add_index :demo_copies, :last_used_at
    add_index :demo_copies, [:ip_digest, :created_at]
  end
end
