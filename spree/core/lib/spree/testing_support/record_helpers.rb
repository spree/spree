module Spree
  module TestingSupport
    # Creates the records specs need most often beyond the fixtures. Each helper is
    # a plain `create!` that fills in what the test is not about, and creates nothing
    # but the record and what a default names. What the test passes is assigned last.
    # State whatever the test relies on.
    #
    #   create_stock_location(name: 'Brooklyn', store: store)
    #   create_api_key(name: 'Back office', store: store, scopes: ['read_orders'])
    module RecordHelpers
      USD_PRICE = [{ currency: 'USD', amount: 19.99 }].freeze

      def create_address(
        first_name: 'John', last_name: 'Doe', company: 'Company', city: 'New York', postal_code: '10118',
        country_code: 'US', state_code: 'NY', phone: '555-555-0199', **attributes
      )
        Spree::Address.create!(
          first_name:, last_name:, company:, city:, postal_code:, country_code:, state_code:, phone:, **attributes
        )
      end

      def create_customer(first_name: 'Jane', last_name: 'Doe', password: 'secret123', **attributes)
        Spree.customer_class.create!(first_name:, last_name:, password:, **attributes)
      end

      def create_store(
        default_currency: 'USD', supported_currencies: 'USD,EUR,GBP', mail_from_address: 'no-reply@example.com', **attributes
      )
        Spree::Store.create!(default_currency:, supported_currencies:, mail_from_address:, **attributes)
      end

      def create_market(currency: 'USD', default_locale: 'en', **attributes)
        Spree::Market.create!(currency:, default_locale:, **attributes)
      end

      # A secret key, unless told otherwise.
      def create_api_key(key_type: 'secret', server_side: false, **attributes)
        Spree::ApiKey.create!(key_type:, server_side:, **attributes)
      end

      def create_product(status: 'active', prices: USD_PRICE, **attributes)
        Spree::Product.create!(status:, prices:, **attributes)
      end

      def create_variant(prices: USD_PRICE, **attributes)
        Spree::Variant.create!(prices:, **attributes)
      end

      # Holds no stock until the test puts some there.
      def create_stock_location(
        country_code: 'US', state_code: 'NY', active: true, backorderable_default: true, propagate_all_variants: false,
        **attributes
      )
        Spree::StockLocation.create!(
          country_code:, state_code:, active:, backorderable_default:, propagate_all_variants:, **attributes
        )
      end

      def create_delivery_method(calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10), **attributes)
        Spree::DeliveryMethod.create!(calculator:, **attributes)
      end

      # A text field on products, unless told otherwise.
      def create_custom_field_definition(
        resource_type: 'Spree::Product', namespace: 'custom', field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true, **attributes
      )
        Spree::CustomFieldDefinition.create!(resource_type:, namespace:, field_type:, storefront_visible:, **attributes)
      end

      def create_credit_card(
        payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
        cc_type: 'visa', month: 12, year: 1.year.from_now.year, verification_value: 123, **attributes
      )
        Spree::CreditCard.create!(payment_method:, name:, number:, cc_type:, month:, year:, verification_value:, **attributes)
      end

      # Paid by credit card, and not processed yet.
      def create_payment(
        payment_method: spree_payment_methods(:credit_card), source: spree_credit_cards(:ready_to_ship), amount: 45.75,
        **attributes
      )
        Spree::Payment.create!(payment_method:, source:, amount:, **attributes)
      end

      def create_refund(reason: Spree::RefundReason.create!(name: 'Goodwill 1'), status: 'completed', **attributes)
        Spree::Refund.create!(reason:, status:, **attributes)
      end

      def create_store_credit(created_by: spree_admin_users(:admin), currency: 'USD', **attributes)
        Spree::StoreCredit.create!(created_by:, currency:, **attributes)
      end

      # One unit of the order's first fulfillment item, coming back.
      def create_return(order:, store: order.store, stock_location: spree_stock_locations(:warehouse), **attributes)
        item = order.fulfillment_items.first
        line = Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)
        Spree::Return.create!(order:, store:, stock_location:, return_line_items: [line], **attributes)
      end

      # The same unit going back for another variant of its product.
      def create_exchange(
        order:, store: order.store, stock_location: spree_stock_locations(:warehouse),
        new_variant: create_variant(product: order.fulfillment_items.first.variant.product), **attributes
      )
        item = order.fulfillment_items.first
        line = Spree::ExchangeLineItem.new(
          fulfillment_item: item, line_item: item.line_item, original_variant: item.variant, new_variant: new_variant, quantity: 1
        )
        Spree::Exchange.create!(order:, store:, stock_location:, exchange_line_items: [line], **attributes)
      end

      def create_seller_transfer(provider: 'Spree::PayoutProvider::System', kind: 'earning', currency: 'USD', **attributes)
        Spree::SellerTransfer.create!(provider:, kind:, currency:, **attributes)
      end
    end
  end
end
