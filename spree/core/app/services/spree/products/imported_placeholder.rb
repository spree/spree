module Spree
  module Products
    # An archived stand-in for a product that historical orders sold but the
    # catalog no longer has. An imported order line needs a variant, so the
    # order import creates one placeholder per unmatched SKU, or per line name
    # when the SKU is blank, and marks it in metadata.
    #
    # A placeholder is taken over, never duplicated: when a product or variant
    # is later saved with the placeholder's SKU, the order lines move to that
    # variant and the placeholder goes (see Spree::Variant#take_over_imported_placeholder).
    module ImportedPlaceholder
      MARK = 'imported_placeholder'.freeze

      module_function

      # @param product [Spree::Product]
      # @return [Boolean]
      def placeholder?(product)
        product.present? && product.metadata[MARK].present?
      end

      # The placeholder variant holding a SKU in a store.
      #
      # @return [Spree::Variant, nil]
      def find_by_sku(store, sku, lock: false)
        return if sku.blank?

        variants_of(store).lock(lock).
          where(Spree::Variant.arel_table[:sku].lower.eq(sku.to_s.strip.downcase)).
          includes(:product).
          find { |variant| placeholder?(variant.product) }
      end

      # The placeholder variant created for a line with no SKU.
      #
      # @return [Spree::Variant, nil]
      def find_by_name(store, name, lock: false)
        Spree::Product.i18n.lock(lock).where(name: name.to_s.strip).
          where(store_id: store.id, seller_id: nil, status: 'archived').
          find { |product| placeholder?(product) && product.default_variant&.sku.blank? }&.default_variant
      end

      # The placeholder for a line's SKU, or for its name when it has no SKU,
      # created when there is none. Order groups are imported in parallel, so
      # the store row's lock makes them take turns, and the lookup locks the
      # rows it reads, which also shows one another group has just committed.
      #
      # @return [Spree::Variant]
      def find_or_create_for(store:, sku:, name:, price:, currency:)
        Spree::Store.lock.find(store.id)
        existing = sku.present? ? find_by_sku(store, sku, lock: true) : find_by_name(store, name, lock: true)
        existing || create!(store: store, name: name.presence || sku, sku: sku, price: price, currency: currency)
      end

      # Creates an archived product with one variant for an unmatched line.
      #
      # @return [Spree::Variant]
      def create!(store:, name:, sku:, price:, currency:)
        result = Spree.product_create_workflow.call(
          store: store,
          attributes: {
            name: name.to_s.strip.presence || sku,
            sku: sku.to_s.strip,
            status: 'archived',
            metadata: { MARK => true },
            prices: [{ amount: price, currency: currency }]
          }
        )
        raise ActiveRecord::RecordInvalid, result.value if result.failure?

        result.value.default_variant
      end

      # Moves a placeholder's order lines onto the variant that took its SKU,
      # then removes the placeholder, which nothing uses any more.
      #
      # @param placeholder [Spree::Variant]
      # @param to [Spree::Variant]
      def hand_over(placeholder, to:)
        Spree::LineItem.where(variant_id: placeholder.id).update_all(variant_id: to.id, updated_at: Time.current)
        Spree::FulfillmentItem.where(variant_id: placeholder.id).update_all(variant_id: to.id, updated_at: Time.current)
        destroy_unused(placeholder.product)
      end

      # Removes a placeholder product once no order line uses it.
      #
      # @param product [Spree::Product]
      def destroy_unused(product)
        return unless placeholder?(product)
        return if Spree::LineItem.exists?(variant_id: Spree::Variant.with_deleted.where(product_id: product.id).select(:id))

        product.destroy!
      end

      def variants_of(store)
        Spree::Variant.joins(:product).where(Spree::Product.table_name => { store_id: store.id, seller_id: nil })
      end
    end
  end
end
