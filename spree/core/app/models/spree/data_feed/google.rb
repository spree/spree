module Spree
  class DataFeed::Google < DataFeed
    # Google takes one data source per language and currency, so the feed
    # has a file for every market the default channel sells in and every
    # language that market supports.
    #
    # @return [Array<Array(Spree::Market, String)>]
    def file_targets
      store.markets.order(:position).flat_map do |market|
        market.supported_locales_list.map { |locale| [market, locale] }
      end
    end

    class << self
      def label
        'Google Merchant Center Feed'
      end

      def provider_name
        'google'
      end

      def presenter_class
        Spree::DataFeeds::GooglePresenter
      end
    end
  end
end
