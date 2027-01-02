module Spree
  module Products
    # Updates a product, reconciling the variants and media the payload
    # carries (see Spree::Products::NestedAttributes — both are full
    # replacements).
    #
    # Handlers reading `product.changes` in :validate see the pending edit
    # before it is written, which is what makes rules like "price may not
    # drop below cost" expressible without a model validation.
    class Update < Spree::Workflow
      include Spree::Products::NestedAttributes
      include Spree::Products::SellerOptions
      include Spree::Products::SlugConflict

      hooks :validate, :after_update

      # `product` — the record with the pending attributes assigned, so a
      # :validate handler reads `product.changes` to see the edit.

      # @param product [Spree::Product]
      # @param attributes [Hash]
      # @param seller [Spree::Seller, nil] the seller writing, passed only by the
      #   Seller API: the options a save names that the marketplace lacks are
      #   added under the store's rule for sellers
      # @return [Spree::ServiceModule::Result] value is the product
      def perform(product:, attributes: {}, seller: nil)
        super

        step :assign_attributes
        step :refuse_review_status_write
        step :refuse_seller_options
        run_hooks :validate

        # Its own savepoint, so a refused save inside a caller's transaction
        # still takes back the options it added.
        ApplicationRecord.transaction(requires_new: true) do
          step :add_seller_options
          step :save_product
          step :apply_nested_attributes
          run_hooks :after_update
        end

        success(product)
      end

      private

      def assign_attributes
        # See Spree::Products::Create — string-keyed hashes reach this from
        # host apps and importers, and a missed key would send the nested
        # payload to the ActiveRecord collection setter instead.
        attrs = attributes.to_h.with_indifferent_access
        @status_in_payload = attrs.key?(:status)

        # Held back: variants and media are reconciled after the save, so a
        # :validate handler reads `product.changes` describing the edit itself
        # rather than a half-applied collection.
        @variants_params = attrs[:variants]
        @media_params = attrs[:media]
        @digital_assets_params = attrs[:digital_assets]
        product.assign_attributes(attrs.except(:variants, :media, :digital_assets))
      end

      # Leaving review is a decision, and a decision belongs to Approve or
      # Reject — they are what record who made it. A plain status write would
      # put a product on sale with nobody's name against it, so it refuses
      # (docs/plans/6.0-seller-product-submission.md).
      #
      # Only what this call asked for: the CSV importer assigns attributes
      # itself and hands over an already-dirty record, so reading the record
      # rather than the payload would refuse every re-imported row whose
      # product happens to be in review.
      def refuse_review_status_write
        return unless @status_in_payload
        return unless product.status_changed?
        return unless product.status_was.in?(Spree::Product::REVIEW_STATUSES)

        reject!(:status_decided_by_review, message: I18n.t('activerecord.errors.models.spree/product.attributes.base.status_decided_by_review'))
      end

      def save_product
        failure(product) unless save_product_guarding_slug(product)
      end

      def apply_nested_attributes
        apply_variants(product, @variants_params)
        apply_media(product, @media_params)
        apply_digital_assets(product, @digital_assets_params)
      end
    end
  end
end
