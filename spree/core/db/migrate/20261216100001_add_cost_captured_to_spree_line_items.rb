class AddCostCapturedToSpreeLineItems < ActiveRecord::Migration[8.1]
  # Whether the line has taken its cost from the variant, so a later save
  # never fills a cost it was added without. Existing lines take true: their
  # cost, or lack of one, is already what they were sold at.
  def change
    add_column :spree_line_items, :cost_captured, :boolean, null: false, default: true
    change_column_default :spree_line_items, :cost_captured, from: true, to: false
  end
end
