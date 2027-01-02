module Spree
  module SampleData
    # Gives a category without a picture one from a URL. Fetching, retrying and
    # giving up work as they do for product images.
    class CategoryImageJob < Spree::Images::SaveFromUrlJob
      # Takes the leading arguments of the parent job, whose retry handler reads the URL from them.
      def perform(category_id, _category_type, external_url)
        category = Spree::Category.find(category_id)
        return if category.image.attached?

        download(external_url) do |file, filename|
          # Checked again under the lock: a merchant may have added one during the download.
          category.with_lock do
            category.update!(image: { io: file, filename: filename }) unless category.image.attached?
          end
        end
      end
    end
  end
end
