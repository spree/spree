module Spree
  module Exports
    class Products < Spree::Export
      # to avoid N+1 queries
      def scope_includes
        includes = [:tax_category, :option_types, :categories, :channels, :seller, { variants: variant_includes }]
        includes << { media: media_includes }
        includes << { custom_fields: :custom_field_definition }
        includes
      end

      def variant_includes
        [
          :prices, :variant_media, :seller,
          { images: media_includes, associated_media: media_includes, stock_levels: :stock_location, option_values: [:option_type] }
        ]
      end

      def media_includes
        { attachment_attachment: :blob }
      end

      def multi_line_csv?
        true
      end

      # The seller scopes which locations the inventory columns cover; their
      # default, worked out once per export, carries the full row's stock.
      def to_csv_options
        @to_csv_options ||= {
          seller: seller,
          custom_field_definitions: custom_field_definitions,
          default_stock_location: default_stock_location
        }
      end

      # A seller's own location, never the marketplace's warehouse.
      def default_stock_location
        store.stock_locations.where(seller_id: seller&.id).active.order_default.first ||
          (store.default_stock_location if seller.blank?)
      end

      # when doing full product export, we want to exclude archived products
      def scope
        if search_params.nil?
          super.where.not(status: 'archived')
        else
          super
        end
      end

      def csv_headers
        headers = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.dup
        headers += custom_fields_headers
        @csv_headers ||= headers
      end
    end
  end
end
