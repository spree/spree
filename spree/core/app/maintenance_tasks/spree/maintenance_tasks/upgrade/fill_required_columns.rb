module Spree
  module MaintenanceTasks
    module Upgrade
      # Spree 6.3 makes the columns below required in the database
      # (docs/plans/6.2-database-constraints.md). This fills the empty ones that
      # have one right answer, and lists the rest for the merchant:
      #
      # - a boolean becomes false, which is how Spree already reads an empty one,
      #   even where new rows start as true
      # - a record without a store gets the installation's store
      #
      # Leaves `updated_at` alone: it decides when a cart counts as abandoned.
      class FillRequiredColumns < Spree::MaintenanceTask
        supports_dry_run
        no_collection

        LISTED_IDS = 20

        BOOLEANS = {
          'Spree::Address' => %w[quick_checkout],
          'Spree::Cart' => %w[accept_marketing],
          'Spree::Category' => %w[hide_from_nav],
          'Spree::CustomFieldDefinition' => %w[searchable sortable],
          'Spree::DataFeed' => %w[active],
          'Spree::DeliveryMethodRule' => %w[active],
          'Spree::DeliveryRate' => %w[selected],
          'Spree::FulfillmentItem' => %w[pending],
          'Spree::Order' => %w[
            confirmation_delivered store_owner_notification_delivered considered_risky accept_marketing signup_for_an_account
          ],
          'Spree::OrderGroup' => %w[confirmation_delivered store_owner_notification_delivered],
          'Spree::PaymentMethod' => %w[active],
          'Spree::Product' => %w[promotionable],
          'Spree::Promotion' => %w[advertise multi_codes],
          'Spree::RefundReason' => %w[active],
          'Spree::ReturnReason' => %w[active],
          'Spree::StockLevel' => %w[backorderable],
          'Spree::StockLocation' => %w[active backorderable_default propagate_all_variants],
          'Spree::TaxCategory' => %w[is_default],
          'Spree::TaxRate' => %w[show_rate_in_label],
          'Spree::Variant' => %w[is_master track_inventory preorderable]
        }.freeze

        STORE_OWNED = %w[
          Spree::DataFeed Spree::Import Spree::Media Spree::Order Spree::ProductType Spree::StockTransfer
          Spree::StoreCredit Spree::Wishlist
        ].freeze

        # Mostly left behind by a deleted store. Giving them this one could put
        # another store's product or discount on sale, mix two category trees,
        # make a second default tax category or charge a tax twice. Only the
        # deleted ones get it.
        LEFT_BY_A_DELETED_STORE = %w[
          Spree::Category Spree::DeliveryMethod Spree::OptionType Spree::PaymentMethod Spree::Product Spree::Promotion
          Spree::StockLocation Spree::TaxCategory Spree::TaxRate
        ].freeze

        # What only the merchant can say. A total is here because zero would make a
        # paid order look unpaid. The locale of an order is not: orders placed
        # before Spree 5.4 never had one.
        LISTED = {
          'Spree::Cart' => %w[
            total_quantity item_total adjustment_total included_tax_total additional_tax_total payment_total delivery_total
            discount_total total
          ],
          'Spree::CouponCode' => %w[code promotion_id],
          'Spree::CreditCard' => %w[payment_method_id],
          'Spree::DataFeed' => %w[name slug],
          'Spree::DeliveryMethod' => %w[name delivery_profile_id delivery_origin_group_id],
          'Spree::DeliveryProfile' => %w[name],
          'Spree::DeliveryRate' => %w[fulfillment_id delivery_method_id],
          'Spree::DeliveryZone' => %w[delivery_profile_id delivery_origin_group_id],
          'Spree::DigitalAsset' => %w[variant_id],
          'Spree::DigitalLink' => %w[access_counter digital_asset_id line_item_id],
          'Spree::Fulfillment' => %w[status stock_location_id],
          'Spree::FulfillmentItem' => %w[status quantity variant_id line_item_id],
          'Spree::GiftCardBatch' => %w[prefix],
          'Spree::LineItem' => %w[variant_id],
          'Spree::MarketCountry' => %w[country_code],
          'Spree::Media' => %w[media_type],
          'Spree::OptionType' => %w[name],
          'Spree::OptionTypeProductType' => %w[option_type_id product_type_id],
          'Spree::OptionValue' => %w[name option_type_id],
          'Spree::OptionValueVariant' => %w[option_value_id variant_id],
          'Spree::Order' => %w[number currency total_quantity additional_tax_total payment_total discount_total],
          'Spree::OrderPromotion' => %w[promotion_id],
          'Spree::Payment' => %w[status],
          'Spree::PaymentCaptureEvent' => %w[status payment_id],
          'Spree::PaymentMethod' => %w[name],
          'Spree::PaymentSource' => %w[payment_method_id],
          'Spree::Policy' => %w[owner_id],
          'Spree::Price' => %w[currency],
          'Spree::Product' => %w[delivery_profile_id],
          'Spree::ProductCategory' => %w[product_id category_id],
          'Spree::ProductOptionType' => %w[product_id option_type_id],
          'Spree::ProductPromotionRule' => %w[product_id promotion_rule_id],
          'Spree::ProductTypeCategory' => %w[product_type_id category_id],
          'Spree::Promotion' => %w[name],
          'Spree::PromotionAction' => %w[type promotion_id],
          'Spree::PromotionActionLineItem' => %w[quantity promotion_action_id variant_id],
          'Spree::PromotionCategory' => %w[name],
          'Spree::PromotionRule' => %w[promotion_id],
          'Spree::PromotionRuleCategory' => %w[promotion_rule_id category_id],
          'Spree::PromotionRuleUser' => %w[promotion_rule_id customer_id],
          'Spree::PurchaseOrder' => %w[status],
          'Spree::Refund' => %w[status payment_id refund_reason_id],
          'Spree::RefundReason' => %w[name],
          'Spree::ReturnReason' => %w[name],
          'Spree::Role' => %w[name],
          'Spree::RoleUser' => %w[role_id user_id],
          'Spree::StockLevel' => %w[stock_location_id variant_id],
          'Spree::StockLocation' => %w[name],
          'Spree::StockMovement' => %w[quantity kind stock_level_id],
          'Spree::StockTransfer' => %w[status number],
          'Spree::Store' => %w[url mail_from_address code],
          'Spree::StoreCredit' => %w[currency],
          'Spree::TaxCategory' => %w[name],
          'Spree::TaxRate' => %w[amount name tax_category_id],
          'Spree::Variant' => %w[product_id],
          'Spree::Wishlist' => %w[name customer_id],
          'Spree::WishlistItem' => %w[variant_id wishlist_id]
        }.freeze

        def process
          BOOLEANS.each { |model_name, columns| columns.each { |column| fill(rows(model_name), column, false) } }
          fill_stores
          LISTED.each { |model_name, columns| columns.each { |column| list(rows(model_name), column) } }
        end

        private

        # With deleted rows, which `NOT NULL` covers too.
        def rows(model_name)
          model_name.constantize.unscoped
        end

        # With two stores there is no telling which one a record belongs to.
        def fill_stores
          store_ids = Spree::Store.limit(2).ids
          store_id = store_ids.first if store_ids.one?

          STORE_OWNED.each { |model_name| fill_store(rows(model_name), store_id) }
          keep_one_default_wishlist(store_id) if store_id && !dry_run?
          LEFT_BY_A_DELETED_STORE.each do |model_name|
            rows = rows(model_name)
            next list(rows, 'store_id') unless rows.klass.column_names.include?('deleted_at')

            fill_store(rows.where.not(deleted_at: nil), store_id)
            list(rows.where(deleted_at: nil), 'store_id')
          end
        end

        # A customer whose old default wishlist had no store may have got a second
        # one since, which is the one they use. After the fill, so that one made
        # while the step runs counts too.
        def keep_one_default_wishlist(store_id)
          defaults = Spree::Wishlist.where(store_id: store_id, is_default: true).where.not(customer_id: nil)
          defaults.group(:customer_id).having('COUNT(*) > 1').maximum(:id).each do |customer_id, newest_id|
            defaults.where(customer_id: customer_id).where.not(id: newest_id).update_all(is_default: false)
          end
        end

        def fill_store(rows, store_id)
          return list(rows, 'store_id') unless store_id

          fill(rows, 'store_id', store_id)
          list(rows, 'store_id') unless dry_run?
        end

        def fill(rows, column, value)
          empty = rows.where(column => nil)
          if dry_run?
            count = empty.count
            tally(:"would_fill_#{name_of(rows, column, '_')}", count) if count.positive?
            return
          end

          empty.in_batches do |batch|
            filled = fill_batch(batch, column, value)
            tally(:"filled_#{name_of(rows, column, '_')}", filled) if filled.positive?
          end
        end

        # A name or an address the store already uses stops its whole batch, so
        # that one goes row by row, and the row that clashes stays empty and is listed.
        def fill_batch(batch, column, value)
          batch.transaction(requires_new: true) { batch.update_all(column => value) }
        rescue ActiveRecord::RecordNotUnique
          batch.ids.count do |id|
            batch.transaction(requires_new: true) { batch.klass.unscoped.where(id: id, column => nil).update_all(column => value) }.positive?
          rescue ActiveRecord::RecordNotUnique
            false
          end
        end

        def list(rows, column)
          empty = rows.where(column => nil)
          count = empty.count
          return if count.zero?

          tally(:"empty_#{name_of(rows, column, '_')}", count)
          ids = empty.order(:id).limit(LISTED_IDS).ids
          report("#{name_of(rows, column, '.')} is empty in #{count} #{'row'.pluralize(count)}: id #{ids.join(', ')}#{', …' if count > ids.size}")
        end

        def name_of(rows, column, separator)
          [rows.table_name, column].join(separator)
        end
      end
    end
  end
end
