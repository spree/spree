# Whether the last event sent for the row was `product.published`. Null on
# rows from before 6.1 until Spree::Publications::AnnounceJob reads them, so
# the column carries no default.
class AddAnnouncedToSpreeProductPublications < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_product_publications, :announced, :boolean
    add_index :spree_product_publications, %i[announced unpublished_at published_at],
              name: 'index_spree_product_publications_on_announcement'
  end
end
