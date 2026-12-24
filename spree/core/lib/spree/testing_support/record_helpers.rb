module Spree
  module TestingSupport
    # Creates the records specs need most often beyond the fixtures. Each helper is
    # a plain `create!` that fills in what the test is not about, and creates nothing
    # but the record and what a default names. State whatever the test relies on.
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
          **attributes, first_name:, last_name:, company:, city:, postal_code:, country_code:, state_code:, phone:
        )
      end

      def create_customer(first_name: 'Jane', last_name: 'Doe', password: 'secret123', **attributes)
        Spree.customer_class.create!(**attributes, first_name:, last_name:, password:)
      end

      def create_store(
        default_currency: 'USD', supported_currencies: 'USD,EUR,GBP', mail_from_address: 'no-reply@example.com', **attributes
      )
        Spree::Store.create!(**attributes, default_currency:, supported_currencies:, mail_from_address:)
      end

      def create_market(currency: 'USD', default_locale: 'en', **attributes)
        Spree::Market.create!(**attributes, currency:, default_locale:)
      end

      # A secret key, unless told otherwise.
      def create_api_key(key_type: 'secret', server_side: false, **attributes)
        Spree::ApiKey.create!(**attributes, key_type:, server_side:)
      end

      def create_product(status: 'active', prices: USD_PRICE, **attributes)
        Spree::Product.create!(**attributes, status:, prices:)
      end

      def create_variant(prices: USD_PRICE, **attributes)
        Spree::Variant.create!(**attributes, prices:)
      end

      # Holds no stock until the test puts some there.
      def create_stock_location(
        country_code: 'US', state_code: 'NY', active: true, backorderable_default: true, propagate_all_variants: false,
        **attributes
      )
        Spree::StockLocation.create!(
          **attributes, country_code:, state_code:, active:, backorderable_default:, propagate_all_variants:
        )
      end

      def create_delivery_method(calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10), **attributes)
        Spree::DeliveryMethod.create!(**attributes, calculator:)
      end

      # A text field on products, unless told otherwise.
      def create_custom_field_definition(
        resource_type: 'Spree::Product', namespace: 'custom', field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true, **attributes
      )
        Spree::CustomFieldDefinition.create!(**attributes, resource_type:, namespace:, field_type:, storefront_visible:)
      end

      def create_credit_card(
        payment_method: spree_payment_methods(:credit_card), name: 'Spree Commerce', number: '4111111111111111',
        cc_type: 'visa', month: 12, year: 1.year.from_now.year, verification_value: 123, **attributes
      )
        Spree::CreditCard.create!(**attributes, payment_method:, name:, number:, cc_type:, month:, year:, verification_value:)
      end

      # Paid by credit card, and not processed yet.
      def create_payment(
        payment_method: spree_payment_methods(:credit_card), source: spree_credit_cards(:ready_to_ship), amount: 45.75,
        **attributes
      )
        Spree::Payment.create!(**attributes, payment_method:, source:, amount:)
      end

      def create_refund(reason: Spree::RefundReason.create!(name: 'Goodwill 1'), status: 'completed', **attributes)
        Spree::Refund.create!(**attributes, reason:, status:)
      end

      def create_store_credit(created_by: spree_admin_users(:admin), currency: 'USD', **attributes)
        Spree::StoreCredit.create!(**attributes, created_by:, currency:)
      end

      def create_seller_transfer(provider: 'Spree::PayoutProvider::System', kind: 'earning', currency: 'USD', **attributes)
        Spree::SellerTransfer.create!(**attributes, provider:, kind:, currency:)
      end
    end
  end
end
