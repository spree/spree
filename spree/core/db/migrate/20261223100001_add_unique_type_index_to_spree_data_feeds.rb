# A store has one feed of each type: a second would list the same products at
# another address.
class AddUniqueTypeIndexToSpreeDataFeeds < ActiveRecord::Migration[8.1]
  def change
    add_index :spree_data_feeds, [:store_id, :type], unique: true
  end
end
