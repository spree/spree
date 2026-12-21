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
            unless feed_file&.file&.attached?
              return render_error(code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:feed_not_ready],
                                  message: I18n.t('spree.api.errors.data_feed_not_ready'), status: :not_found)
            end

            blob = feed_file.file.blob
            return unless stale?(strong_etag: blob.checksum, last_modified: feed_file.generated_at || blob.created_at, public: false)

            response.cache_control.replace(private: true)
            # Not send_blob_stream: Active Storage serves XML as a binary download.
            send_stream(filename: blob.filename.sanitized, disposition: :inline, type: blob.content_type) do |stream|
              blob.download { |chunk| stream.write(chunk) }
            end
          end
        end
      end
    end
  end
end
