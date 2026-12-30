# Meant for uploading a feed to OpenAI, which fetches it from the storefront
# instead. Nothing ever wrote them.
class RemoveUploadColumnsFromSpreeDataFeedFiles < ActiveRecord::Migration[8.1]
  def change
    change_table :spree_data_feed_files, bulk: true do |t|
      t.remove :uploaded_at, type: :datetime
      t.remove :upload_error, type: :string
    end
  end
end
