module Spree
  module Api
    module V3
      module Store
        # Streams a stored product feed file, never a storage address, with
        # what a cache needs to revalidate it instead of fetching it whole.
        module StreamsDataFeedFile
          extend ActiveSupport::Concern

          CHUNK_SIZE = 1.megabyte

          included do
            include ActiveStorage::Streaming

            # The default channel's gate applies instead, in #stream_data_feed_file.
            allow_guest_storefront_access!
          end

          private

          # @param feed_file [Spree::DataFeedFile, nil]
          def stream_data_feed_file(feed_file)
            # A feed is the default channel's catalog with its prices, so that
            # channel's guest policy applies, whichever channel the key is
            # bound to.
            channel = current_store.default_channel
            if channel&.storefront_login_required? || channel&.storefront_prices_hidden?
              return render_authentication_required(I18n.t('spree.api.errors.storefront_login_required'))
            end

            # The store, country and language come from headers, so a cache
            # must keep one copy for each.
            response.headers['Vary'] = 'X-Spree-Api-Key, X-Spree-Country, X-Spree-Locale'
            # Every link in a file starts with the storefront URL setting, so a
            # file is not served once the store has cleared it.
            return render_feed_not_ready if current_store.preferred_storefront_url.blank?
            return render_feed_not_ready unless feed_file&.file&.attached?

            blob = feed_file.file.blob
            # The blob is created when the file is written; generated_at is when
            # its rendering started.
            # A weak ETag, because a proxy that compresses the file weakens a
            # strong one, which would then never match again.
            return unless stale?(etag: blob.checksum, last_modified: blob.created_at, public: false)

            # Fetched whole before the response starts: a stream cannot report
            # an error, so storage failing part way would serve half a feed as
            # a complete one.
            blob.open do |file|
              response.cache_control.replace(private: true)
              # Not send_blob_stream: Active Storage serves XML as a binary download.
              send_stream(filename: blob.filename.sanitized, disposition: :inline, type: blob.content_type) do |stream|
                while (chunk = file.read(CHUNK_SIZE))
                  stream.write(chunk)
                end
              end
            end
          rescue ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError => e
            raise if response.committed?

            Rails.error.report(e, context: { data_feed_file_id: feed_file.id }, source: 'spree.data_feeds')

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
