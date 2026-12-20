class CreateDemoRecords < ActiveRecord::Migration[7.0]
  def change
    create_table :demo_records do |t|
      t.string :system, null: false
      t.string :kind, null: false
      t.jsonb :data, null: false, default: {}
      t.timestamps
    end
    add_index :demo_records, [:system, :kind]
  end
end
