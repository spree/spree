module Spree
  module Api
    module V3
      module Admin
        # Admin CRUD for `Spree::Price`. Covers both base prices
        # (`price_list_id: nil`) and price-list overrides under one
        # resource, filtered via Ransack predicates on the index.
        class PricesController < ResourceController
          include Spree::Api::V3::BulkOperations

          scoped_resource :products

          before_action :require_ids!, only: [:bulk_destroy]
          before_action :require_prices!, only: [:bulk_upsert]

          # variant_id and price_list_id resolve through the current store's
          # scopes (+permitted_params+), so a foreign or unknown id 404s.
          request_params :price do |body|
            body.attribute :variant_id, :id, required: true, on: :create, example: 'variant_xY9'
            body.attribute :currency, :currency, required: true, on: :create, example: 'USD'
            body.attribute :min_quantity, :integer,
              description: 'The quantity a line must reach for this price to apply. Omit for the bottom rung of the ladder. Anything above 1 requires a `price_list_id`.'
            body.attribute :amount, :decimal, nullable: true, example: '19.99'
            body.attribute :compare_at_amount, :decimal, nullable: true, example: '19.99'
            body.attribute :price_list_id, :id,
              nullable: true,
              example: 'pl_aBc123',
              description: 'Omit or null for a base price; a price list for a list override.'
          end

          request_params 'PriceBulkUpsertParams', action: :bulk_upsert do |body|
            body.attribute :prices, :array,
              required: true,
              as: 'PriceBulkUpsertRowParams',
              description: 'Send an empty list to change nothing.' do |price|
              price.attribute :id, :id,
                nullable: true,
                example: 'price_aBc123',
                description: 'Present: updates that row. Absent: upserts on `(variant_id, currency, price_list_id, min_quantity)`.'
              price.attribute :variant_id, :id, required: true, example: 'variant_xY9'
              price.attribute :currency, :currency, required: true, example: 'USD'
              price.attribute :price_list_id, :id,
                nullable: true,
                example: 'pl_aBc123',
                description: 'Omit or null for a base price.'
              price.attribute :min_quantity, :integer,
                description: "The rung of the variant's ladder. Omit for the bottom rung; anything above 1 requires a `price_list_id`. A variant carries at most ten rungs on one list per currency."
              price.attribute :amount, :decimal, nullable: true, example: '19.99'
              price.attribute :compare_at_amount, :decimal, nullable: true, example: '19.99'
            end
          end

          request_params 'PriceBulkDestroyParams', action: :bulk_destroy do |body|
            body.attribute :ids, :array, of: :id, required: true, example: %w[price_aBc123]
          end

          # Bulk-upserts prices on the unique key
          # `(variant_id, currency, price_list_id, min_quantity)` — one row per
          # rung of a variant's ladder (docs/plans/6.0-volume-pricing.md).
          #
          # @return [void]
          def bulk_upsert
            authorize! :create, Spree::Price
            authorize! :update, Spree::Price

            rows = Array(params[:prices]).map { |row| decode_price_row(row) }
            invalid = rows.each_with_index.filter_map do |row, idx|
              missing = %i[variant_id currency].reject { |k| row[k].present? }
              { index: idx, missing: missing } if missing.any?
            end
            if invalid.any?
              return render_error(
                code: 'invalid_prices',
                message: 'Each row must include variant_id and currency.',
                status: :unprocessable_content,
                details: { rows: invalid }
              )
            end

            store_variant_ids = store_variants.where(id: rows.map { |r| r[:variant_id] }).ids.map(&:to_s).to_set
            store_price_list_ids = store_price_lists.where(id: rows.filter_map { |r| r[:price_list_id] }).ids.map(&:to_s).to_set
            foreign = rows.each_with_index.filter_map do |row, idx|
              variant_ok = store_variant_ids.include?(row[:variant_id].to_s)
              price_list_ok = row[:price_list_id].blank? || store_price_list_ids.include?(row[:price_list_id].to_s)
              { index: idx } unless variant_ok && price_list_ok
            end
            if foreign.any?
              return render_error(
                code: 'invalid_prices',
                message: 'Each row must reference a variant and price list in the current store.',
                status: :unprocessable_content,
                details: { rows: foreign }
              )
            end

            result = Spree::Prices::BulkUpsert.call(rows: rows)
            # The quantity check and the cap both live in the service, since
            # every write path reaches it and none of them run model
            # validations (docs/plans/6.0-volume-pricing.md). Each branch is
            # guarded on the key its own failure carries, so a failure mode the
            # service grows later is not reported under one of these names.
            if (invalid = result.error&.value.try(:[], :invalid_quantities))
              return render_error(
                code: 'invalid_min_quantity',
                message: 'Each quantity break must start at a whole number of units.',
                status: :unprocessable_content,
                details: { rows: invalid }
              )
            end

            if (malformed = result.error&.value.try(:[], :malformed_amounts))
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:invalid_money_format],
                message: I18n.t('activerecord.errors.models.spree/price_list.attributes.base.malformed_price').upcase_first,
                status: :unprocessable_content,
                details: { rows: malformed }
              )
            end

            if (negative = result.error&.value.try(:[], :invalid_amounts))
              return render_error(
                code: 'invalid_amount',
                message: I18n.t('activerecord.errors.models.spree/price_list.attributes.base.negative_price').upcase_first,
                status: :unprocessable_content,
                details: { rows: negative }
              )
            end

            if (misplaced = result.error&.value.try(:[], :quantities_on_base_prices))
              return render_error(
                code: 'quantity_on_base_price',
                message: I18n.t('activerecord.errors.models.spree/price_list.attributes.base.quantity_on_base_price').upcase_first,
                status: :unprocessable_content,
                details: { rows: misplaced }
              )
            end

            if (duplicates = result.error&.value.try(:[], :duplicate_quantities))
              return render_error(
                code: 'duplicate_min_quantity',
                message: I18n.t('activerecord.errors.models.spree/price_list.attributes.base.duplicate_quantity').upcase_first,
                status: :unprocessable_content,
                details: { rows: duplicates }
              )
            end

            if (over_cap = result.error&.value.try(:[], :over_cap))
              return render_error(
                code: 'too_many_breaks',
                message: I18n.t(
                  'activerecord.errors.models.spree/price.attributes.min_quantity.too_many_breaks',
                  count: Spree::Price::MAXIMUM_BREAKS_PER_VARIANT
                ).upcase_first,
                status: :unprocessable_content,
                details: { ladders: over_cap }
              )
            end

            if (rising = result.error&.value.try(:[], :rising_ladders))
              return render_error(
                code: 'price_rises_with_quantity',
                message: I18n.t('activerecord.errors.models.spree/price_list.attributes.base.price_rises_with_quantity').upcase_first,
                status: :unprocessable_content,
                details: { ladders: rising }
              )
            end

            render json: result.value
          end

          # Soft-deletes the listed prices.
          #
          # @return [void]
          def bulk_destroy
            authorize! :destroy, Spree::Price

            destroy_scope = scope.where(id: decode_ids(params[:ids]))
            destroyed = destroy_scope.count(&:destroy)

            render json: { price_count: destroyed }
          end

          protected

          def model_class
            Spree::Price
          end

          def serializer_class
            Spree.api.admin_price_serializer
          end

          def collection_includes
            {
              variant: [
                :tax_category,
                :prices,
                product: :tax_category,
                option_values: :option_type,
                stock_levels: [:stock_location, :active_stock_reservations]
              ]
            }
          end

          # Disabled: Ransack's default `result(distinct: true)` makes
          # Postgres reject `sort=variant_product_name` because the order
          # column isn't in the DISTINCT select list. The store scope
          # already guarantees one Price row per result.
          def collection_distinct?
            false
          end

          def permitted_params
            permitted = params.permit(*permitted_attributes)
            permitted[:variant_id] = store_variants.find_by_prefix_id!(permitted[:variant_id]).id if permitted[:variant_id].present?
            permitted[:price_list_id] = store_price_lists.find_by_prefix_id!(permitted[:price_list_id]).id if permitted[:price_list_id].present?
            permitted
          end

          private

          def store_variants
            current_store.variants.accessible_by(current_ability, :update)
          end

          def store_price_lists
            current_store.price_lists.accessible_by(current_ability, :update)
          end

          def bulk_record_count_key
            :price_count
          end

          def require_prices!
            return if params.key?(:prices)

            render_error(
              code: 'missing_prices',
              message: 'prices is required (send an empty array to no-op).',
              status: :unprocessable_content
            )
          end

          def decode_price_row(row)
            row = row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h : row.to_h
            row = row.with_indifferent_access

            {
              id: decode_id(row[:id]),
              variant_id: decode_id(row[:variant_id]),
              price_list_id: row.key?(:price_list_id) ? decode_id(row[:price_list_id]) : nil,
              currency: row[:currency],
              min_quantity: row[:min_quantity],
              amount: row[:amount],
              compare_at_amount: row[:compare_at_amount]
            }.compact
          end

          # A prefixed id that names no record is kept as sent, so the row
          # fails the store check. Dropped, an unknown `price_list_id` would
          # read as the base price and overwrite it.
          def decode_id(value)
            return nil if value.blank?

            Spree::PrefixedId.prefixed_id?(value) ? Spree::PrefixedId.decode_prefixed_id(value) || value : value
          end
        end
      end
    end
  end
end
