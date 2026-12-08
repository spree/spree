module Spree
  module CSV
    class CustomerPresenter
      include Spree::CSV::CustomFieldsHelper

      HEADERS = [
        'First Name',
        'Last Name',
        'Email',
        'Accepts Email Marketing',
        'Company',
        'Address 1',
        'Address 2',
        'City',
        'Province',
        'Province Code',
        'Country',
        'Country Code',
        'Zip',
        'Phone',
        'Total Spent',
        'Total Orders',
        'Tags'
      ].freeze

      def initialize(customer, store)
        @customer = customer
        @store = store
      end

      attr_accessor :customer, :store

      def call
        csv = [
          customer.first_name,
          customer.last_name,
          customer.email,
          customer.accepts_email_marketing ? I18n.t('spree.say_yes') : I18n.t('spree.say_no'),
          customer.address&.company,
          customer.address&.address1,
          customer.address&.address2,
          customer.address&.city,
          customer.address&.state_text,
          customer.address&.state_code,
          customer.address&.country&.name,
          customer.address&.country&.iso,
          customer.address&.postal_code,
          customer.phone,
          store_orders.where(currency: store&.default_market&.currency).sum(:total),
          store_orders.count,
          customer.tag_list
        ]

        csv += custom_fields_for_csv(customer, store)

        csv
      end

      private

      def store_orders
        return Spree::Order.none if store.nil?

        customer.completed_orders_for_store(store)
      end
    end
  end
end
