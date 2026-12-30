# A market's return window and withdrawal period.
class AddPreferencesToSpreeMarkets < ActiveRecord::Migration[8.1]
  def change
    change_table :spree_markets do |t|
      if t.respond_to?(:jsonb)
        t.jsonb :preferences
      else
        t.json :preferences
      end
    end
  end
end
