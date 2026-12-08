module Spree
  module Api
    module V3
      module Admin
        # Admin API Customer Serializer
        # Full customer data including admin-only fields
        class CustomerSerializer < V3::CustomerSerializer
          without_formatted_money

          typelize failed_attempts: :number,
                   tags: [:string, multi: true],
                   internal_note: [:string, nullable: true], internal_note_html: [:string, nullable: true],
                   metadata: 'Record<string, unknown>',
                   orders_count: :number,
                   total_spent: :string,
                   last_order_completed_at: [:string, nullable: true],
                   default_billing_address_id: [:string, nullable: true],
                   default_shipping_address_id: [:string, nullable: true],
                   customer_group_ids: [:string, multi: true],
                   email_marketing_consent_source: [:string, nullable: true],
                   anonymized_at: [:string, nullable: true],
                   anonymized: :boolean

          # Admin-only attributes
          attributes :failed_attempts, :metadata, :email_marketing_consent_source,
                     created_at: :iso8601, updated_at: :iso8601

          attribute :anonymized_at do |user|
            user.anonymized_at&.iso8601
          end

          attribute :anonymized, &:anonymized?

          attribute :tags do |user|
            user.tags.map(&:name) # not pluck as we preload tags
          end

          attribute :internal_note do |user|
            user.respond_to?(:internal_note) ? Spree::RichTextHelper.to_plain_text(user.internal_note).presence : nil
          end

          attribute :internal_note_html do |user|
            user.respond_to?(:internal_note) ? user.internal_note.presence : nil
          end

          prefixed_id_attributes default_billing_address_id: :bill_address, default_shipping_address_id: :ship_address

          # Order aggregates: prefer attributes precomputed on the scope (see
          # CustomersController#scope) to avoid N+1 on list endpoints. Fall
          # back to per-user queries when not preloaded (e.g. show endpoint
          # for a freshly loaded record).
          attribute :orders_count do |user|
            user.attributes['orders_count']&.to_i || store_completed_orders(user).count
          end

          attribute :total_spent do |user|
            amount = user.attributes['total_spent'] || store_completed_orders(user).sum(:total)
            Spree::Money::Rounding.format(amount, request_store&.default_currency)
          end

          attribute :last_order_completed_at do |user|
            value = if user.attributes.key?('last_order_completed_at')
                      user.attributes['last_order_completed_at']
                    else
                      store_completed_orders(user).maximum(:completed_at)
                    end
            value.respond_to?(:iso8601) ? value.iso8601 : value
          end

          # Override inherited associations to use admin serializers
          many :addresses, resource: proc { Spree.api.admin_address_serializer }, if: proc { expand?('addresses') }
          one :bill_address, key: :default_billing_address, resource: proc { Spree.api.admin_address_serializer }, if: proc { expand?('default_billing_address') }
          one :ship_address, key: :default_shipping_address, resource: proc { Spree.api.admin_address_serializer }, if: proc { expand?('default_shipping_address') }

          # Override the inherited always-on store association to gate it behind
          # expand? — the admin customers index serializes many rows and an
          # always-on association would fire one query per row.
          one :newsletter_subscriber,
              resource: proc { Spree.api.admin_newsletter_subscriber_serializer },
              if: proc { expand?('newsletter_subscriber') } do |user, params|
            store = params&.dig(:store) || Spree::Current.store
            user.newsletter_subscriber(store)
          end

          # Customers are global; what hangs off them belongs to a store, so
          # each list below holds this store's rows only. Filtered in memory so
          # a preloaded page of customers costs no query per row.
          many :orders,
               proc { |orders, params| in_store(orders, params) },
               resource: proc { Spree.api.admin_order_serializer },
               if: proc { expand?('orders') }

          many :store_credits,
               proc { |store_credits, params| in_store(store_credits, params) },
               resource: proc { Spree.api.admin_store_credit_serializer },
               if: proc { expand?('store_credits') }

          # Saved through this store's payment methods only, as the customer's
          # credit_cards and payment_sources endpoints list them.
          many :credit_cards,
               resource: proc { Spree.api.admin_credit_card_serializer },
               if: proc { expand?('credit_cards') },
               source: proc { |params|
                 credit_cards.where(payment_method_id: (params[:store] || Spree::Current.store).payment_methods.select(:id))
               }

          many :payment_sources,
               resource: proc { Spree.api.admin_payment_source_serializer },
               if: proc { expand?('payment_sources') },
               source: proc { |params|
                 Spree::PaymentSource.where(customer: self,
                                            payment_method_id: (params[:store] || Spree::Current.store).payment_methods.select(:id))
               }

          attribute :customer_group_ids do |user|
            self.class.in_store(user.customer_groups, params).map(&:prefixed_id)
          end

          many :customer_groups,
               proc { |customer_groups, params| in_store(customer_groups, params) },
               resource: proc { Spree.api.admin_customer_group_serializer },
               if: proc { expand?('customer_groups') }

          # Membership rows only — standing over a parent is a question for the
          # standing filter, not a claim of membership.
          many :companies,
               proc { |companies, params| in_store(companies, params) },
               resource: proc { Spree.api.admin_company_serializer },
               if: proc { expand?('companies') }

          expandable_custom_fields admin: true

          # @param records [Enumerable<#store_id>]
          # @return [Array] the records belonging to the request's store
          def self.in_store(records, params)
            store_id = (params&.dig(:store) || Spree::Current.store)&.id
            records.select { |record| record.store_id == store_id }
          end

          private

          def request_store
            current_store || Spree::Current.store
          end

          def store_completed_orders(user)
            user.orders.complete.where(store_id: request_store&.id)
          end
        end
      end
    end
  end
end
