module Spree
  module Api
    module V3
      module Store
        module Companies
          # The company's exemption certificates. Members send one and may take
          # it back until staff decide; they never change one or its status. A
          # division answers with those of the company it belongs to and
          # refuses changes, as it does for tax numbers.
          class TaxExemptionCertificatesController < BaseController
            include Spree::Api::V3::StreamsPrivateFile

            SUBMISSION_WINDOW = 1.hour

            # Everyone who sees the company's details sees where its
            # certificates stand. The scanned form carries signatures and
            # sometimes personal data, so only those who may send one read it.
            before_action -> { require_permission!('read_company_profile') }, only: [:index, :show]
            before_action -> { require_permission!('write_company_profile') }, except: [:index, :show]
            before_action :set_resource, only: [:show, :destroy, :download]

            # Each one is an email to staff. Counted for the company, so more
            # accounts don't mean more certificates, and after the permission
            # check, so nobody else uses up its share.
            rate_limit to: Spree::Api::Config[:rate_limit_tax_exemption_certificates], within: SUBMISSION_WINDOW,
                       store: Rails.cache, name: 'submit', only: :create, by: -> { @parent.id },
                       with: -> { render_submission_limit }
            rate_limit to: Spree::Api::Config[:rate_limit_tax_exemption_certificates], within: SUBMISSION_WINDOW,
                       store: Rails.cache, name: 'upload', only: :upload, by: -> { @parent.id },
                       with: -> { render_submission_limit }

            before_action :ensure_tax_details_open, only: [:upload, :destroy]

            request_params 'CreateTaxExemptionCertificateUploadParams', action: :upload do |body|
              body.attribute :filename, :string, required: true, example: 'resale-certificate.pdf'
              body.attribute :content_type, :string, required: true, example: 'application/pdf'
              body.attribute :byte_size, :integer, required: true
              body.attribute :checksum, :string,
                             required: true,
                             description: 'Base64-encoded MD5 digest of the file; the storage service checks the bytes against it.'
            end

            request_params 'CreateTaxExemptionCertificateParams', action: :create do |body|
              body.attribute :certificate_number, :string, required: true, example: 'TX-RESALE-0042'
              body.attribute :tax_exemption_reason_id, :id,
                             required: true,
                             description: 'One of the reasons listed by `GET /store/tax_exemption_reasons`.'
              body.attribute :issuing_authority, :string, nullable: true, example: 'Texas Comptroller'
              body.attribute :issued_at, :datetime, nullable: true, example: '2026-01-15'
              body.attribute :expires_at, :datetime,
                             nullable: true,
                             example: '2027-12-31',
                             description: 'A date alone holds through the end of that day in the store\'s time zone.'
              body.attribute :country_code, :country,
                             nullable: true,
                             description: 'Where the certificate holds. Omit it and `state_code` for one valid everywhere.'
              body.attribute :state_code, :string, nullable: true, example: 'TX'
              body.attribute :document_signed_id, :string,
                             nullable: true,
                             permit: false,
                             description: 'A `signed_id` from this company\'s `upload` endpoint. PDF, JPEG, PNG, HEIC or WebP, up to 10 MB.'
            end

            # POST .../tax_exemption_certificates/upload
            #
            # Prepares a private upload. The declared size and type are checked
            # before any storage URL is made; sending the certificate checks
            # the stored bytes again.
            def upload
              file_upload = Spree::FileUpload.for_private_document(
                Spree::TaxExemptionCertificate, :document,
                store: current_store, **params.permit(*declared_permitted_attributes).to_h.symbolize_keys
              )

              if file_upload.save
                render json: Spree.api.file_upload_serializer.new(file_upload, params: serializer_params).to_h, status: :created
              else
                render_validation_error(file_upload.errors)
              end
            end

            # POST .../tax_exemption_certificates
            def create
              render_change(
                Spree.tax_exemption_certificate_submit_workflow.call(
                  company: @parent, customer: current_user, attributes: certificate_attributes,
                  document_signed_id: params[:document_signed_id].presence&.to_s
                )
              ) { |certificate| render json: serialize_resource(certificate), status: :created }
            end

            # DELETE .../tax_exemption_certificates/:id
            def destroy
              render_change(Spree.tax_exemption_certificate_withdraw_workflow.call(certificate: @resource)) { head :no_content }
            end

            # GET .../tax_exemption_certificates/:id/download
            #
            # Only under the certificate's own company: the permission was
            # checked on the company in the URL, and a role on a division says
            # nothing about the company above it.
            def download
              own = @resource.company_id == @parent.id
              raise ActiveRecord::RecordNotFound unless own && @resource.submitted_by_customer? && @resource.document.attached?

              super
            end

            protected

            def model_class
              Spree::TaxExemptionCertificate
            end

            def serializer_class
              Spree.api.tax_exemption_certificate_serializer
            end

            def scope
              Spree::TaxExemptionCertificate.where(company: @parent.legal_entity)
            end

            def collection_includes
              [{ company: :store }, :tax_exemption_reason, { document_attachment: :blob }]
            end

            def private_file
              @resource.document
            end

            private

            # Sending one checks this in its workflow, under a lock.
            def ensure_tax_details_open
              refusal = @parent.tax_details_refusal
              render_refusal(refusal, I18n.t("spree.#{refusal}")) if refusal
            end

            # The reason is read through the store, so another store's is a 404.
            def certificate_attributes
              attributes = params.permit(*declared_permitted_attributes).to_h.symbolize_keys
              reason_id = attributes.delete(:tax_exemption_reason_id)
              return attributes if reason_id.blank?

              attributes.merge(tax_exemption_reason: current_store.tax_exemption_reasons.find_by_prefix_id!(reason_id))
            end

            def render_change(result)
              return yield(result.value) if result.success?

              reason = result.error.value
              return render_refusal(reason[:code], reason[:message]) if reason.is_a?(Hash)

              render_result_error(result)
            end

            def render_refusal(code, message)
              render_error(code: ERROR_CODES.fetch(code.to_sym), message: message, status: :unprocessable_content)
            end

            def render_submission_limit
              render_rate_limited(limit: Spree::Api::Config[:rate_limit_tax_exemption_certificates], retry_after: SUBMISSION_WINDOW)
            end
          end
        end
      end
    end
  end
end
