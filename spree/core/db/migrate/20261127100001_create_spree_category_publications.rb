class CreateSpreeCategoryPublications < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_category_publications do |t|
      t.references :category, null: false, index: false
      t.references :channel, null: false
      t.datetime :published_at
      t.datetime :unpublished_at
      # Whether the last event sent for the row was `category.published`.
      t.boolean :announced, null: false, default: false
      t.timestamps
    end

    add_index :spree_category_publications, %i[category_id channel_id], unique: true,
                                                                        name: 'index_spree_category_publications_on_category_and_channel'
    add_index :spree_category_publications, %i[announced unpublished_at published_at],
              name: 'index_spree_category_publications_on_announcement'
  end
end
