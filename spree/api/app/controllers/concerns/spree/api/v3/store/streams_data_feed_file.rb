module Spree
  module Api
    module V3
      module Store
        # Streams a stored product feed file, never a storage address, with
        # what a cache needs to revalidate it instead of fetching it whole.
        module StreamsDataFeedFile
          extend ActiveSupport::Concern

          included do
            include ActiveStorage::Streaming
          end

          private

          # @param feed_file [Spree::DataFeedFile, nil]
          def stream_data_feed_file(feed_file)
            # A feed is the default channel's catalog, so that channel's login
            # gate applies, whichever channel the key is bound to.
            if current_store.default_channel&.storefront_login_required?
              return render_authentication_required(I18n.t('spree.api.errors.storefront_login_required'))
            end

            # The store, country and language come from headers, so a cache
            # must keep one copy for each.
            response.headers['Vary'] = 'X-Spree-Api-Key, X-Spree-Country, X-Spree-Locale'
            return render_feed_not_ready unless feed_file&.file&.attached?

            blob = feed_file.file.blob
            # Checked before the response starts, so bytes missing from
            # storage answer with an error instead of an empty success.
            return render_feed_not_ready unless blob.service.exist?(blob.key)
            return unless stale?(strong_etag: blob.checksum, last_modified: feed_file.generated_at || blob.created_at, public: false)

            response.cache_control.replace(private: true)
            # Not send_blob_stream: Active Storage serves XML as a binary download.
            send_stream(filename: blob.filename.sanitized, disposition: :inline, type: blob.content_type) do |stream|
              blob.download { |chunk| stream.write(chunk) }
            end
          end

          def render_feed_not_ready
            render_error(code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:feed_not_ready],
                         message: I18n.t('spree.api.errors.data_feed_not_ready'), status: :not_found)
          end
        end
      end
    end
  end
end
