module Spree
  module Products
    # The options a seller's product save names that the marketplace lacks.
    # Checked before the :validate hook and added as the first step inside
    # the workflow's transaction, so a refused product leaves none behind
    # (docs/plans/6.2-seller-permissions.md). Staff pass no seller: their
    # saves keep creating what they name through `Variant#options=`.
    module SellerOptions
      extend ActiveSupport::Concern

      private

      def refuse_seller_options
        return if seller.nil?

        if unknown_seller_options.size > Spree::OptionAdditions::MAX_ADDED
          message = I18n.t('spree.errors.messages.too_many_new_options', count: unknown_seller_options.size, max: Spree::OptionAdditions::MAX_ADDED)
          product.errors.add(:variants, :too_many_new_options, message: message)
          return failure(product)
        end

        refusals = seller_option_additions.refusals(requested_option_pairs, unknown: unknown_seller_options)
        return if refusals.empty?

        Spree::OptionAdditions.add_refusal_errors(product.errors, refusals)
        failure(product)
      end

      # Before the variants are written: `Variant#set_option_value` would
      # otherwise create them as staff do, filterable and unattributed.
      def add_seller_options
        return if seller.nil?

        seller_option_additions.add!(requested_option_pairs, unknown: unknown_seller_options)
      end

      def unknown_seller_options
        @unknown_seller_options ||= seller_option_additions.unknown(requested_option_pairs)
      end

      def seller_option_additions
        @seller_option_additions ||= Spree::OptionAdditions.new(store: product.store, seller: seller)
      end

      def requested_option_pairs
        @requested_option_pairs ||= Spree::OptionAdditions.option_pairs(@variants_params)
      end
    end
  end
end
