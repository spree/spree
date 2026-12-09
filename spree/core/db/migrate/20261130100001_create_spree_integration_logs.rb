# One row per call an integration makes to its third-party service, kept so a
# merchant can read what was sent and answered. See docs/plans/decisions.md
# (2026-11-30). No foreign key: the row is written after the caller's
# transaction ends, and core adds none elsewhere.
class CreateSpreeIntegrationLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_integration_logs do |t|
      t.references :integration, null: false, index: false
      t.string :operation, null: false
      t.integer :status
      t.string :error
      t.integer :duration_ms, null: false, default: 0
      if t.respond_to?(:jsonb)
        t.jsonb :request
        t.jsonb :response
      else
        t.json :request
        t.json :response
      end

      t.datetime :created_at, null: false
    end

    add_index :spree_integration_logs, [:integration_id, :created_at]
    add_index :spree_integration_logs, :created_at
  end
end
