module Spree
  module Api
    module V3
      module Store
        # Serves a stored product feed file, never a storage address, with
        # what a cache needs to revalidate it instead of fetching it whole.
        module StreamsDataFeedFile
          extend ActiveSupport::Concern

          private

          # @param feed_file [Spree::DataFeedFile, nil]
          def stream_data_feed_file(feed_file)
            # The country and language may come as headers, so a cache must
            # keep one copy per pair.
            response.headers['Vary'] = 'X-Spree-Country, X-Spree-Locale'
            return render_feed_not_ready unless feed_file&.file&.attached?

            blob = feed_file.file.blob
            return unless stale?(strong_etag: blob.checksum, last_modified: feed_file.generated_at || blob.created_at, public: false)

            response.cache_control.replace(private: true)
            # Read whole before the response starts, so bytes missing from
            # storage answer with an error instead of an empty success. Not
            # send_blob_stream: Active Storage serves XML as a binary download.
            body = blob.download
            send_data body, filename: blob.filename.sanitized, disposition: :inline, type: blob.content_type
          rescue ActiveStorage::FileNotFoundError
            response.cache_control.clear
            response.headers.except!('ETag', 'Last-Modified')
            render_feed_not_ready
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
