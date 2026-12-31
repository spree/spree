module Spree
  module Api
    module V3
      module Store
        # The kinds of tax number a form can offer, named in the request's
        # language: those Spree names and those an extension checks.
        class TaxIdentifierKindsController < Store::BaseController
          # The sign-up form asks for a company's number before anyone can sign in.
          allow_guest_storefront_access!

          # GET /api/v3/store/tax_identifier_kinds
          def index
            render json: {
              data: Spree::TaxIdentifier.available_kinds.map { |kind| Spree.api.tax_identifier_kind_serializer.new(kind).to_h }
            }
          end
        end
      end
    end
  end
end
