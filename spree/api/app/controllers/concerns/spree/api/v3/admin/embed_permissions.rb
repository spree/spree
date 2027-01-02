module Spree
  module Api
    module V3
      module Admin
        # Keeps records another permission guards out of a response.
        #
        # An endpoint is gated on its own resource's key, but expanding an
        # association pulls in whole records of another kind — a customer's
        # orders, an order's payments, a gift card's customer. Without this a
        # role cleared only for customers could read every order through
        # `?expand=orders`. Each segment of an expand path is checked, so
        # `orders.payments` needs both keys.
        #
        # Gift card codes are bearer credentials that ride along on every
        # order, so serializers show them in full only to a caller who may read
        # gift cards and masked to everyone else. Customer records embedded in
        # a rule (a promotion's or a price list's customer rule) are shown only
        # to a caller who may read customers; the rule keeps its `customer_ids`.
        # Seller records embedded in a commission rule follow the same rule
        # under `read_sellers`.
        #
        # A filter or a sort is a question about the records it reaches, so it
        # follows the same table: `q[orders_email_start]` on gift cards needs
        # `read_orders`, as `expand=orders` does. Without the key the condition
        # is ignored, as an expand path is.
        #
        # A staff record embedded to say who acted (a gift card's issuer, a
        # task run's initiator, a connection's owner) names that person to
        # every caller. Their roles and the stores they can reach are shown
        # only to a caller who may read staff.
        module EmbedPermissions
          extend ActiveSupport::Concern

          # Association name in an expand path => the catalog key it needs.
          EXPANSION_PERMISSIONS = {
            'order' => 'read_orders',
            'orders' => 'read_orders',
            'payment' => 'read_payments',
            'payments' => 'read_payments',
            'payment_splits' => 'read_payments',
            'fulfillment' => 'read_fulfillments',
            'fulfillments' => 'read_fulfillments',
            'shipments' => 'read_fulfillments',
            'refund' => 'read_refunds',
            'refunds' => 'read_refunds',
            'line_item' => 'read_orders',
            'line_items' => 'read_orders',
            'customer' => 'read_customers',
            'customers' => 'read_customers',
            # The deprecated name of a gift card's and a price rule's customers.
            'users' => 'read_customers',
            'gift_card' => 'read_gift_cards',
            'gift_cards' => 'read_gift_cards',
            'store_credit' => 'read_store_credits',
            'store_credits' => 'read_store_credits',
            # A payment method's record is settings, also read alongside the
            # payments made through it; a key for customers alone, whose saved
            # cards name one, must not read it through them.
            'payment_method' => %w[read_settings read_payments],
            'payment_methods' => %w[read_settings read_payments],
            'promotion' => 'read_promotions',
            'promotions' => 'read_promotions',
            'coupon_code' => 'read_promotions',
            'coupon_codes' => 'read_promotions',
            # A provider's setup, which may call the provider, is settings.
            'agent_payment_requirements' => 'read_settings',
            # The admin user serializer is nested in gift cards, task runs and
            # tokens; its sessions carry IP addresses and its inviter is
            # another staff member. Its roles and stores follow
            # `staff_records` below.
            'sessions' => 'read_staff',
            'inviter' => 'read_staff',
            'spree_roles' => 'read_staff',
            # The operator's view of a seller carries billing and payout
            # settings. An order, a product or a stock location names its
            # seller by id, which is all a caller without this key is owed.
            'seller' => 'read_sellers',
            'sellers' => 'read_sellers',
            'added_by_seller' => 'read_sellers'
          }.freeze

          # Attribute name => the catalog key a filter or a sort on it needs,
          # on whichever record it is reached through. A variant's purchase
          # cost is product data, although stock and order lists may filter on
          # the variant's name and SKU.
          ATTRIBUTE_PERMISSIONS = {
            'cost_price' => 'read_products',
            'cost_currency' => 'read_products'
          }.freeze

          # Ransack's auth object for a caller of the Admin API (see
          # Spree::RansackableAttributes). The model an endpoint lists is always
          # filterable: the endpoint's own key covers it.
          class FilterAudience
            include ActiveModel::Model
            include ActiveModel::Attributes

            attribute :root
            attribute :permitted
            attribute :attribute_permitted

            def may_filter?(model)
              model.base_class == root.base_class || permitted.call(model)
            end

            def may_filter_attribute?(_model, name)
              attribute_permitted.call(name.to_s)
            end
          end

          protected

          def filter_audience(root = model_class)
            FilterAudience.new(root: root, permitted: method(:filter_permitted?),
                               attribute_permitted: method(:attribute_filter_permitted?))
          end

          def expand_list
            super.select { |path| path.split('.').all? { |segment| expansion_permitted?(segment) } }
          end

          def serializer_params
            super.merge(gift_card_codes: holds_permission?('read_gift_cards'),
                        customer_records: holds_permission?('read_customers'),
                        fulfillment_records: holds_permission?('read_fulfillments'),
                        payment_records: holds_permission?('read_payments'),
                        product_records: holds_permission?('read_products'),
                        seller_records: holds_permission?('read_sellers'),
                        staff_records: holds_permission?('read_staff'))
          end

          private

          # A model is guarded under the name an expand path reaches it by,
          # whatever the association that leads to it is called.
          def filter_permitted?(model)
            # A role says what a staff member may do, as `staff_records` does.
            return holds_permission?('read_staff') if model <= Spree::Role

            name = model <= Spree.customer_class ? 'customer' : model.base_class.model_name.element
            expansion_permitted?(name) && expansion_permitted?(name.pluralize)
          end

          def attribute_filter_permitted?(name)
            key = ATTRIBUTE_PERMISSIONS[name]
            key.nil? || holds_permission?(key)
          end

          def expansion_permitted?(segment)
            keys = Array(EXPANSION_PERMISSIONS[segment])
            keys.empty? || keys.any? { |key| holds_permission?(key) }
          end
        end
      end
    end
  end
end
