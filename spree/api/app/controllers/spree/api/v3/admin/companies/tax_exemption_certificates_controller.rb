module Spree
  module Api
    module V3
      module Admin
        module Companies
          # A company's exemption evidence. Accepting one is a decision, so it
          # runs through the verify workflow rather than a status write, and a
          # verified certificate is revoked rather than deleted.
          class TaxExemptionCertificatesController < BaseController
            include ActiveStorage::SetCurrent

            request_params :tax_exemption_certificate do |body|
              body.attribute :certificate_number, :string, required: true, on: :create,
                example: 'DE-RESALE-7'
              body.attribute :tax_exemption_reason_id, :id, required: true, on: :create,
                description: "One of the store's active tax exemption reasons. The tax provider receives its `code`."
              body.attribute :issuing_authority, :string, nullable: true, example: 'Finanzamt Berlin'
              body.attribute :issued_at, :datetime, nullable: true
              body.attribute :expires_at, :datetime, nullable: true
              body.attribute :country_code, :country,
                nullable: true,
                description: 'Where the certificate holds. Omit it and `state_code` for one valid everywhere.'
              body.attribute :state_code, :string, nullable: true
              body.attribute :document_signed_id, :string,
                description: "A `signed_id` from `files.upload()` with `visibility: 'private'`."
              body.attribute :metadata, :hash
            end

            before_action :authorize_parent_access!
            # Re-declaring the filter replaces the inherited options, so the
            # standard actions have to be listed alongside the custom ones.
            before_action :set_resource, only: [:show, :update, :destroy, :verify, :revoke, :download]

            # PATCH /api/v3/admin/companies/:company_id/tax_exemption_certificates/:id/verify
            def verify
              result = Spree.tax_exemption_certificate_verify_workflow.call(
                certificate: @resource,
                verified_by: try_spree_current_user
              )

              render_result(result)
            end

            # PATCH .../:id/revoke — withdrawing evidence that was accepted.
            def revoke
              render_result(Spree.tax_exemption_certificate_revoke_workflow.call(certificate: @resource))
            end

            # DELETE .../:id — under the lock verifying takes, so one a
            # colleague accepts meanwhile is not removed.
            def destroy
              @resource.with_lock { super }
            end

            # GET .../:id/download — streamed rather than redirected, so the
            # document is never reachable without admin credentials.
            def download

              unless @resource.document.attached?
                return render_error(
                  code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                  message: 'Certificate has no attached document',
                  status: :unprocessable_content
                )
              end

              send_data(
                @resource.document.download,
                filename: @resource.document.filename.to_s,
                type: @resource.document.content_type || 'application/octet-stream',
                disposition: 'attachment'
              )
            end

            protected

            # Fetching the document is a read of the certificate, so it takes the
            # read scope and the :show ability rather than being classed as a
            # write because it isn't index or show. Without this a key holding
            # read_customers is refused its own certificate.
            READ_ACTIONS = %w[index show download].freeze

            def read_actions
              READ_ACTIONS
            end

            def action_kind
              READ_ACTIONS.include?(action_name) ? 'read' : 'write'
            end

            def model_class
              Spree::TaxExemptionCertificate
            end

            def serializer_class
              Spree.api.admin_tax_exemption_certificate_serializer
            end

            def scope
              @parent.tax_exemption_certificates
            end

            def collection_includes
              [:tax_exemption_reason, :submitted_by, { document_attachment: :blob }]
            end

            # Read through the store, so another store's reason is a 404
            # rather than a certificate pointing across stores.
            def permitted_params
              attributes = params.permit(*declared_permitted_attributes)
              return attributes if attributes[:tax_exemption_reason_id].blank?

              attributes.except(:tax_exemption_reason_id).merge(
                tax_exemption_reason: current_store.tax_exemption_reasons.find_by_prefix_id!(attributes[:tax_exemption_reason_id])
              )
            end

            def build_resource
              super.tap { |certificate| certificate.status ||= 'pending' }
            end

            # The custom actions are not permissions of their own: accepting or
            # withdrawing is updating, fetching the document is reading.
            def authorize_resource!(resource = @resource, action = action_name.to_sym)
              mapped = case action
                       when :verify, :revoke then :update
                       when :download then :show
                       else action
                       end

              authorize!(mapped, resource)
            end
          end
        end
      end
    end
  end
end
