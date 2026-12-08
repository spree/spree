class AddExternalUrlToSpreeMedia < ActiveRecord::Migration[8.1]
  def change
    # Text, like the custom field value it replaces: a signed address can run
    # to thousands of characters. Not indexed: a file is looked up by its
    # address within one product's media.
    add_column :spree_media, :external_url, :text, if_not_exists: true
  end
end
