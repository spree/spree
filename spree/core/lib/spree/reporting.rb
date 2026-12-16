require 'spree/reporting/registry'
require 'spree/reporting/default_vocabulary'
require 'spree/reporting/query'
require 'spree/reporting/schema'
require 'spree/reporting/result'
require 'spree/reporting/counter_result'
require 'spree/reporting/counters'
require 'spree/reporting/hydration'
require 'spree/reporting/adapters/base'
require 'spree/reporting/adapters/live'

module Spree
  # Semantic reporting layer (see docs/plans/6.0-analytics-semantic-layer.md).
  #
  # Developers extend the vocabulary through the registry:
  #
  #   Spree.reporting.metric :wholesale_margin, sql: '...', base: :line_items, format: :money
  #   Spree.reporting.dimension :warehouse, base: :orders, column: :stock_location_id, lookup: 'Spree::StockLocation'
  #   Spree.reporting.counter :orders_on_hold, count: ->(store, channel:) { store.orders.on_hold.count }
  #
  # Consumers (Admin API, dashboard, saved reports, AI tools) compose queries
  # against registered names only — see Spree::Reporting::Query.
  module Reporting
    # Public URL for a media row a hydrated dimension carries, or nil when the
    # record has no file. Mirrors the Admin API's `thumbnail_url`: the `small`
    # variant when the file can be resized (a video's poster for a video row),
    # the original upload otherwise.
    #
    # @param media [Spree::Media, nil]
    # @param variant_name [Symbol] a key of Spree::Config.product_image_variant_sizes
    # @return [String, nil]
    def self.image_url(media, variant_name: :small)
      url_helpers = Rails.application.routes.url_helpers
      still = media.is_a?(Spree::Media) ? media.still_image : nil
      if still&.variable? && Spree::Config.product_image_variant_sizes.key?(variant_name)
        return url_helpers.cdn_image_url(still.variant(variant_name))
      end

      attachment = media.respond_to?(:attachment) ? media.attachment : media
      return nil unless attachment.respond_to?(:attached?) && attachment.attached?

      url_helpers.cdn_image_url(attachment)
    end

    class UnknownMember < StandardError
      attr_reader :kind, :name, :valid

      def initialize(kind, name, valid)
        @kind = kind
        @name = name
        @valid = valid
        super("Unknown reporting #{kind}: #{name}. Valid #{kind.to_s.pluralize}: #{valid.join(', ')}")
      end
    end

    class InvalidQuery < StandardError; end
  end
end
