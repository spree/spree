# What the file scan found: row and group counts, the distinct values a type
# collects, and the preflight summary shown before an import starts.
# See docs/plans/6.2-csv-import-presets-and-order-import.md.
class AddScanToSpreeImports < ActiveRecord::Migration[8.1]
  def change
    change_table :spree_imports do |t|
      if t.respond_to?(:jsonb)
        t.jsonb :scan
      else
        t.json :scan
      end
    end
  end
end
