module Spree
  module Api
    module V3
      module Store
        # Streams a product feed file to the storefront, which serves it on its
        # own domain. Only a server-side key reads one: a feed is the whole
        # catalog in one file (docs/plans/6.2-product-feeds.md).
        class DataFeedsController < Store::BaseController
          include Spree::Api::V3::Store::StreamsDataFeedFile

          before_action :require_server_side_key

          # GET /api/v3/store/data_feeds/:slug?country=us&locale=en
          def show
            data_feed = current_store.data_feeds.active.find_by!(slug: params.expect(:slug))
            raise ActiveRecord::RecordNotFound unless data_feed.is_a?(Spree::DataFeed::Google)

            market, locale = requested_market_and_locale

            stream_data_feed_file(data_feed.files.find_by(market: market, locale: locale))
          end

          private

          def require_server_side_key
            return if server_side_key_request?

            render_error(code: ERROR_CODES[:access_denied], message: I18n.t('spree.api.errors.data_feed_server_side_key_required'),
                         status: :forbidden)
          end

          # Matched exactly: the Store API's fallbacks to the default market
          # and language would serve another market's prices at a mistyped
          # address.
          def requested_market_and_locale
            country = Spree::Country.by_iso(string_param(:country).presence || request.headers['x-spree-country'].presence)
            market = current_store.market_for_country(country) if country
            locale = string_param(:locale).presence || request.headers['x-spree-locale'].presence
            raise ActiveRecord::RecordNotFound unless market&.supported_locales_list&.include?(locale)

            [market, locale]
          end
        end
      end
    end
  end
end
