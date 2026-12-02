module Spree
  module Products
    class Duplicator
      prepend ::Spree::ServiceModule::Base

      def call(product:, include_images: true)
        new_product = duplicate_product(product, include_images)

        # don't dup the actual variants, just the characterising types. Gate on
        # option_types (not has_variants?, which is >1) so a single option-bearing
        # variant still carries its option types across.
        new_product.option_types = product.option_types if product.option_types.any?

        # allow site to do some customization
        new_product.send(:duplicate_extra, product) if new_product.respond_to?(:duplicate_extra)
        new_product.save

        new_product.persisted? ? success(new_product) : failure(new_product, duplicate_error_message(new_product))
      end

      protected

      def duplicate_product(product, include_images)
        @assigned_skus = Set.new

        product.dup.tap do |new_product|
          new_product.translations.each do |t|
            t.name = "COPY OF #{t.name}"
            t.slug = nil
          end

          new_product.status = :draft
          new_product.name = "COPY OF #{product.name}"
          new_product.categories = product.categories
          new_product.channels = product.channels
          product.market_availability_entries.each do |entry|
            new_product.market_availability_entries.build(market_id: entry.market_id)
          end
          new_product.created_at = nil
          new_product.deleted_at = nil
          new_product.updated_at = nil
          new_product.tag_list = product.tag_list
          new_product.default_variant_id = nil
          new_product.variants = product.variants.map { |variant| duplicate_variant(variant, include_images) }
        end
      end

      def duplicate_variant(variant, include_images)
        new_variant = variant.dup
        new_variant.sku = sku_generator(variant)
        new_variant.deleted_at = nil
        # A clone is the operator's own row, so it never carries somebody
        # else's listing across: `dup` would copy a seller's offer wholesale,
        # their id and delivery profile with it
        # (docs/plans/6.0-seller-master-catalog-listings.md).
        new_variant.seller_id = nil
        new_variant.delivery_profile_id = nil
        # It keeps its source's status, so a draft or archived row stays off
        # sale. A review status belongs to offers only, so an offer awaiting
        # or refused review comes across as a draft.
        new_variant.status = variant.status.in?(Variant::REVIEW_STATUSES) ? 'draft' : variant.status
        new_variant.option_values = variant.option_values.map { |option_value| option_value }
        new_variant.prices = duplicate_prices(variant.prices)
        new_variant.stock_levels = duplicate_stock_levels(variant.stock_levels)

        variant.images.each { |image| duplicate_image(image, new_variant) } if include_images

        new_variant
      end

      def duplicate_prices(prices)
        prices.map do |price|
          new_price = price.dup
          new_price.created_at = nil
          new_price.updated_at = nil
          new_price
        end
      end

      def duplicate_stock_levels(stock_levels)
        stock_levels.map do |stock_level|
          new_stock_level = stock_level.dup
          new_stock_level.count_on_hand = 0
          # A promise belongs to the order that made it, never to a copy of the
          # product it was made against. Carried over, the duplicate would open
          # holding stock for someone else's order and read as negative.
          new_stock_level.allocated_count = 0
          new_stock_level
        end
      end

      def duplicate_image(image, viewable)
        new_image = image.dup
        new_image.viewable = viewable
        new_image.attachment.attach(image.attachment.blob)
        new_image.save
        new_image
      end

      def sku_generator(variant)
        return '' if variant.sku.blank?

        store_product_ids = Product.with_deleted.where(store_id: variant.store_id).select(:id)
        # Matched the way the SKU uniqueness check compares, without regard
        # to case, and within the seller scope the copy will have. A copy drops
        # an offer's seller, so that is the product's seller, not the source's.
        sku_pattern = Variant.arel_table[:sku].matches("%#{Variant.sanitize_sql_like(variant.sku)}", '\\', false)
        latest_match = Variant.with_deleted.for_seller(variant.product.seller_id).
                       where(product_id: store_product_ids).where(sku_pattern).order(:created_at, :id).last

        # Two sellers may share a SKU on one product, and both copies become
        # first-party rows saved together, so a copy also avoids the SKUs its
        # siblings were just given.
        sku = "COPY OF #{(latest_match || variant).sku}"
        sku = "COPY OF #{sku}" while @assigned_skus.include?(sku.downcase)
        @assigned_skus << sku.downcase
        sku
      end

      def duplicate_error_message(new_product)
        errors = []
        errors << new_product.errors.full_messages

        new_product.variants.each do |variant|
          errors << variant.errors.full_messages
        end

        errors.flatten.to_sentence
      end
    end
  end
end
