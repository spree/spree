module Spree
  module Api
    module V3
      module Store
        class PoliciesController < Store::ResourceController
          include Spree::Api::V3::HttpCaching
          include Spree::Api::V3::Store::PermalinkLookup

          # Legal texts meant for the public: a visitor reads the terms before
          # agreeing to them on the sign-up form.
          allow_guest_storefront_access!

          protected

          def model_class
            Spree::Policy
          end

          def serializer_class
            Spree.api.policy_serializer
          end

          def find_resource
            find_by_id_or_permalink!(scope, params[:id])
          end

          def scope
            super.order(:name)
          end
        end
      end
    end
  end
end
