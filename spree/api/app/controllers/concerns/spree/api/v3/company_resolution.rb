module Spree
  module Api
    module V3
      # Lets a catalog read name the company the customer buys for, in the
      # +X-Spree-Company+ header. Everything that depends on the buyer then
      # follows that company: the products shown, their prices, price breaks
      # and quantity rules. Without the header the customer's only company
      # applies, as {Spree::Current#standing_company_for} says.
      #
      # The company is looked up among those the customer has standing over:
      # the ones they are a member of and the divisions below them. One they
      # may not buy for is refused, never replaced by other prices. An unknown
      # company and someone else's get the same answer, so the header does not
      # tell which companies exist.
      #
      # Only controllers that declare +resolves_buying_company!+ read the
      # header. A cart has its own company, so cart endpoints never do.
      module CompanyResolution
        extend ActiveSupport::Concern

        COMPANY_HEADER = 'X-Spree-Company'.freeze

        included do
          class_attribute :resolves_buying_company, instance_writer: false, default: false

          before_action :set_buying_company, if: :resolves_buying_company?
        end

        class_methods do
          # Declares that this controller's responses follow the company named
          # in the header.
          def resolves_buying_company!
            self.resolves_buying_company = true
          end
        end

        protected

        # The company named, for the serializers' pricing context. Left out
        # when the request names none.
        def serializer_params
          @buying_company ? super.merge(company: @buying_company) : super
        end

        # An answer stored for one company is not replayed for another.
        def idempotency_partition
          company_id = request.headers[COMPANY_HEADER].presence if resolves_buying_company?
          company_id ? [*super, company_id] : super
        end

        private

        def set_buying_company
          company_id = request.headers[COMPANY_HEADER].presence
          return if company_id.nil?
          return unless require_authentication!

          company = storefront_access_policy.scope(current_store.companies).find_by_prefix_id(company_id)
          refusal = company ? company.purchase_refusal_for(current_user) : :invalid
          return render_company_refusal(refusal) if refusal

          @buying_company = company
          Spree::Current.buy_for(company, customer: current_user)
        end

        def render_company_refusal(refusal)
          code = refusal == :not_active ? :company_not_active : :company_not_permitted

          render_error(code: ErrorHandler::ERROR_CODES[code], message: I18n.t("spree.api.errors.#{code}"), status: :forbidden)
        end
      end
    end
  end
end
