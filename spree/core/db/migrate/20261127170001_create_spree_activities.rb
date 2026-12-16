# Timelines: one row per step taken on a record, such as a placed order,
# written as it happens and never changed, except a comment its author edits
# (docs/plans/6.1-order-timeline.md).
class CreateSpreeActivities < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_activities do |t|
      # The record whose timeline it is on, such as an order.
      t.references :subject, polymorphic: true, null: false, index: false
      # The event that recorded it (`payment.completed`), or `comment`.
      t.string :kind, null: false
      t.string :category, null: false
      t.references :actor, polymorphic: true, index: { name: 'index_spree_activities_on_actor' }
      t.references :order_change
      t.text :body
      if t.respond_to?(:jsonb)
        t.jsonb :details
      else
        t.json :details
      end
      t.datetime :created_at, null: false
      # When a comment was last edited; never set on any other entry.
      t.datetime :edited_at
    end

    add_index :spree_activities, [:subject_type, :subject_id, :created_at], name: 'index_spree_activities_on_subject_and_created_at'
  end
end
