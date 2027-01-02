module Spree
  module Products
    class AutoMatchCollections
      prepend ::Spree::ServiceModule::Base

      # Re-evaluates a product against the rules of its store's collections,
      # through Spree::Collections::RegenerateProducts narrowed to it.
      #
      # @param product [Spree::Product]
      # @param changed [Array<Symbol, String>, nil] what changed about the
      #   product (see Spree::CollectionRule.reads): only collections with a
      #   rule that reads it are re-evaluated. nil for every collection with rules
      # @return [Spree::ServiceModule::Base::Result]
      def call(product:, changed: nil)
        return if product.blank?

        collections = Spree::Collection.automatic.where(store_id: product.store_id)
        collections = collections.with_rule_types(Spree::CollectionRule.reading(changed)) if changed

        collections.includes(:rules, :store).find_each do |collection|
          Spree::Collections::RegenerateProducts.call(collection: collection, product_ids: [product.id])
        end

        success(product)
      end
    end
  end
end
