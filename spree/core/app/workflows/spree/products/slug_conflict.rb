module Spree
  module Products
    # Saves a product, turning a slug that another write took first into a
    # validation error instead of a 500.
    #
    # The slug uniqueness validation reads the table before the write, so two
    # writes giving the same slug at once both pass it and the second one hits
    # the database's unique index (on the product or on its translation).
    # That is the same answer the validation gives when it does see the clash:
    # the slug is taken.
    #
    # Callers run the save inside its own savepoint (see Create and Update), so
    # the failed statement is rolled back with it when the flow aborts.
    module SlugConflict
      extend ActiveSupport::Concern

      private

      # @param product [Spree::Product]
      # @return [Boolean]
      def save_product_guarding_slug(product)
        product.save
      rescue ActiveRecord::RecordNotUnique => e
        raise unless slug_conflict?(e)

        product.errors.add(:slug, :taken, value: product.slug)
        false
      end

      def slug_conflict?(error)
        error.message.to_s.match?(/slug/i)
      end
    end
  end
end
