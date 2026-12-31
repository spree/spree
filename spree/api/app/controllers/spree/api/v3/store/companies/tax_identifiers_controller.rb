module Spree
  module Api
    module V3
      module Store
        module Companies
          # A company's own tax numbers, one per kind, in the shape of the
          # customer's (`/customers/me/tax_identifiers`). Only a legal entity
          # holds them: a division answers with those of the company it belongs
          # to, the nearest one of kind `company` in its `ancestors`, and
          # refuses changes.
          class TaxIdentifiersController < BaseController
            before_action -> { require_permission!('read_company_profile') }, only: [:index, :show]
            before_action -> { require_permission!('write_company_profile') }, only: [:update, :destroy]
            skip_before_action :set_resource
            before_action :require_kind!, only: [:show, :update, :destroy]

            request_params('TaxIdentifierParams', action: :update) do |body|
              body.include_attributes Spree::Api::V3::TaxIdentifierRequestSchema
            end

            # GET /api/v3/store/companies/:company_id/tax_identifiers
            #
            # Not paginated: a company has a handful of registrations.
            def index
              render json: { data: serialize_collection(tax_identifiers.order(:id).to_a) }
            end

            # GET /api/v3/store/companies/:company_id/tax_identifier
            def show
              render json: serialize_resource(find_tax_identifier)
            end

            # PUT /api/v3/store/companies/:company_id/tax_identifier
            def update
              change_tax_details do
                resource = @parent.tax_identifiers.find_or_initialize_by(kind: permitted_params[:kind])
                resource.assign_attributes(value: permitted_params[:value], changed_by_customer: true)

                if resource.save
                  render json: serialize_resource(resource), status: resource.previously_new_record? ? :created : :ok
                else
                  render_validation_error(resource.errors)
                end
              end
            end

            # DELETE /api/v3/store/companies/:company_id/tax_identifier
            def destroy
              change_tax_details do
                find_tax_identifier.destroy!
                head :no_content
              end
            end

            protected

            def model_class
              Spree::TaxIdentifier
            end

            def serializer_class
              Spree.api.tax_identifier_serializer
            end

            def permitted_params
              params.permit(*declared_permitted_attributes)
            end

            private

            # Under the company's lock, so two members saving a number of the
            # same kind at once don't collide, and staff closing the company
            # are not overtaken.
            def change_tax_details
              @parent.with_lock do
                refusal = tax_details_refusal
                next yield if refusal.nil?

                render_error(code: ERROR_CODES[refusal], message: I18n.t("spree.#{refusal}"), status: :unprocessable_content)
              end
            end

            def tax_details_refusal
              return :company_not_legal_entity unless @parent.legal_entity?

              :company_closed unless @parent.tax_details_open_to_members?
            end

            def tax_identifiers
              Spree::TaxIdentifier.where(owner: @parent.legal_entity)
            end

            def find_tax_identifier
              tax_identifiers.find_by!(kind: request.params['kind'].to_s)
            end

            def require_kind!
              return if params[:kind].present?

              render_error(
                code: ERROR_CODES[:parameter_missing],
                message: 'kind is required — name the registration to read, replace or remove',
                status: :unprocessable_content
              )
            end
          end
        end
      end
    end
  end
end
