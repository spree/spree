module Spree
  module Imports
    # Saves a product image named in an import file, with the position and
    # alt text the file gives it, through the same download as any image
    # from a URL.
    class SaveImageJob < Spree::Images::SaveFromUrlJob
      # @param product_id [Integer]
      # @param url [String]
      # @param media [Hash] `position`, `alt`, the `variant_id` to link it to,
      #   and `skip_events` to save it without publishing events
      # @return [void]
      def perform(product_id, url, media = {})
        @media = media.to_h.symbolize_keys
        download = [product_id, 'Spree::Product', url, nil, @media[:position], @media[:variant_id]]
        return super(*download) unless @media[:skip_events]

        # The import's "Notify integrations" switch reaches its images too.
        Spree::Events.disable { super(*download) }
      end

      def fetched_url
        arguments[1]
      end

      private

      def assign_media_attributes(image)
        image.alt = @media[:alt] if @media[:alt].present?
      end
    end
  end
end
