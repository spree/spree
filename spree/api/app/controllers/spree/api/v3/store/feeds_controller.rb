module Spree
  module Api
    module V3
      module Store
        # The keyless feed URL shipped since 5.4. It serves the default
        # store's default market in that market's default language, from
        # storage. Deprecated: the storefront serves feeds at
        # /{country}/{locale}/feeds/{slug}.xml. Removed in 6.5.
        class FeedsController < Store::BaseController
          include Spree::Api::V3::Store::StreamsDataFeedFile

          DEPRECATED_AT = Time.utc(2026, 12, 21).to_i
          UPGRADE_GUIDE = 'https://spreecommerce.org/docs/developer/upgrades/6.1-to-6.2#product-feeds-are-generated-in-the-background'.freeze

          # Its own, because anyone can call this address: slow downloads here
          # must not keep the storefront from reading its feeds.
          KEYLESS_DOWNLOAD_SLOTS = Concurrent::Semaphore.new(1)

          skip_before_action :authenticate_api_key!
          skip_before_action :authenticate_user
          before_action :set_deprecation_headers

          # GET /api/v3/store/feeds/:slug.xml
          def show
            data_feed = current_store.data_feeds.active.find_by!(slug: params.expect(:slug))
            # Newer than this address, so nobody has it registered here.
            raise ActiveRecord::RecordNotFound if data_feed.is_a?(Spree::DataFeed::OpenAi)

            market = current_store.default_market

            stream_data_feed_file(data_feed.files.find_by(market: market, locale: market&.default_locale))
          end

          protected

          # The URL carries no key, so it reads the default store, as it
          # always has.
          def current_store
            @current_store ||= Spree::Store.default
          end

          private

          def data_feed_download_slots
            KEYLESS_DOWNLOAD_SLOTS
          end

          # None, because each waiting request holds a server thread.
          def data_feed_download_wait
            0
          end

          def set_deprecation_headers
            response.headers['Deprecation'] = "@#{DEPRECATED_AT}"
            response.headers['Link'] = %(<#{UPGRADE_GUIDE}>; rel="deprecation")
          end
        end
      end
    end
  end
end
