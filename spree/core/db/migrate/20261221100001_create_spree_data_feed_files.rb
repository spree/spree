# One row per generated product feed file: a Google feed has one per market
# and language, an OpenAI feed one for its market. See
# docs/plans/6.2-product-feeds.md.
class CreateSpreeDataFeedFiles < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_data_feed_files do |t|
      t.references :data_feed, null: false, index: false
      t.references :market, null: false
      # Never null: an OpenAI file stores its market's default locale, so the
      # unique index below covers it on databases that treat nulls as distinct.
      t.string :locale, null: false
      t.datetime :generated_at
      t.integer :item_count, null: false, default: 0
      t.string :error_code
      t.datetime :uploaded_at
      t.string :upload_error

      t.timestamps
    end

    add_index :spree_data_feed_files, [:data_feed_id, :market_id, :locale], unique: true

    change_table :spree_data_feeds, bulk: true do |t|
      t.datetime :stale_at
      t.references :market, null: true, foreign_key: { to_table: :spree_markets }
    end
  end
end
