module Spree
  module Collections
    class RemoveProducts
      prepend Spree::ServiceModule::Base
      include Spree::ProductMemberships

      # Removes hand-picked products from the given collections and re-packs
      # positions. Products a collection's rules matched stay: removing one
      # would only last until the rules ran again, so keeping it out takes an
      # exclusion. A hand-picked product the rules also match comes back as a
      # rule member once the collection is regenerated.
      #
      # @param collections [Array<Spree::Collection>]
      # @param products [Array<Spree::Product>]
      # @param source [String] `manual` for hand-picked rows; `rule` when an
      #   exclusion removes what the rules matched
      # @return [Spree::ServiceModule::Base::Result]
      def call(collections:, products:, source: 'manual')
        return if collections.blank? || products.blank?

        @source = source
        collections.each(&:claim_unknown_membership_sources!)
        remove_memberships(collections, products)
        collections.each(&:enqueue_regenerate_products) if source == 'manual'
        success(true)
      end

      private

      def membership_class = Spree::ProductCollection
      def group_class = Spree::Collection

      def removable_memberships(memberships)
        memberships.where(source: @source)
      end

      # In SQL, so a row regeneration deleted meanwhile is not written back.
      def repack_positions(collection_ids)
        Spree::ProductCollection.repack_positions(collection_ids)
      end

      def refresh_group_counters(collection_ids)
        Spree::Collection.reset_counters_in_bulk(collection_ids, :product_collections)
      end
    end
  end
end
