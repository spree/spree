module Spree
  module Api
    module V3
      module Store
        # The custom fields a shopper fills in: an order's at checkout, a
        # customer's at registration and from their account, a company's when it
        # is registered and from its profile. Storefronts render their forms from this list, with each
        # field's type, label and rules. Filter it with
        # `q[resource_type_eq]=order`, `customer` or `company`.
        class CustomFieldDefinitionsController < Store::ResourceController
          include Spree::Api::V3::HttpCaching

          # The sign-up form needs its fields before anyone can sign in. A session
          # that ran out still gets a 401, so a client renews it instead of taking
          # the shorter list for guests as complete.
          allow_guest_storefront_access! if: -> { extract_token.blank? }

          protected

          def model_class
            Spree::CustomFieldDefinition
          end

          def serializer_class
            Spree.api.custom_field_definition_serializer
          end

          # Writable fields are always storefront visible, so nothing admin-only is reachable from here.
          # A guest who has to sign in first sees the sign-up form's fields and no others.
          def scope
            definitions = super.storefront_writable.storefront_visible.order(:resource_type, :namespace, :key)
            guest_before_required_login? ? definitions.asked_at_sign_up(current_store) : definitions
          end
        end
      end
    end
  end
end
