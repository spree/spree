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
        # `orders.payments` needs both keys. Filters and sorts through an
        # association are held to the same rule (Spree::AssociationPermissions).
        #
        # Gift card codes are bearer credentials that ride along on every
        # order, so serializers show them in full only to a caller who may read
        # gift cards and masked to everyone else. Customer records embedded in
        # a rule (a promotion's or a price list's customer rule) are shown only
        # to a caller who may read customers; the rule keeps its `customer_ids`.
        # Seller records embedded in a commission rule follow the same rule
        # under `read_sellers`.
        #
        # A staff record embedded to say who acted (a gift card's issuer, a
        # task run's initiator, a connection's owner) names that person to
        # every caller. Their roles and the stores they can reach are shown
        # only to a caller who may read staff.
        module EmbedPermissions
          extend ActiveSupport::Concern

          # @deprecated Use Spree::AssociationPermissions::KEYS. Removed in 6.4.
          EXPANSION_PERMISSIONS = Spree::AssociationPermissions::KEYS
          deprecate_constant :EXPANSION_PERMISSIONS

          protected

          def expand_list
            super.select { |path| path.split('.').all? { |segment| expansion_permitted?(segment) } }
          end

          # Filters and sorts are held to the same rule as expansions.
          def ransack_search_auth_object
            association_permissions
          end

          def serializer_params
            super.merge(gift_card_codes: holds_permission?('read_gift_cards'),
                        customer_records: holds_permission?('read_customers'),
                        payment_records: holds_permission?('read_payments'),
                        product_records: holds_permission?('read_products'),
                        seller_records: holds_permission?('read_sellers'),
                        staff_records: holds_permission?('read_staff'))
          end

          private

          def expansion_permitted?(segment)
            association_permissions.permitted?(segment)
          end

          def association_permissions
            @association_permissions ||= Spree::AssociationPermissions.new { |key| holds_permission?(key) }
          end
        end
      end
    end
  end
end
