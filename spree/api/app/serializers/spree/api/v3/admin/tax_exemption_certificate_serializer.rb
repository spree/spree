module Spree
  module Api
    module V3
      module Admin
        # Written on its own rather than extending the store's, which hides the
        # files staff attached and offers members' actions.
        class TaxExemptionCertificateSerializer < V3::BaseSerializer
          typelize certificate_number: :string, tax_exemption_reason_id: :string, status: [:string, enum: Spree::TaxExemptionCertificate.statuses, enum_type_name: 'TaxExemptionCertificateStatus'],
                   issuing_authority: [:string, nullable: true],
                   issued_at: [:string, nullable: true], expires_at: [:string, nullable: true],
                   verified_at: [:string, nullable: true],
                   company_id: :string,
                   submitted_by_customer: [:boolean, comment: 'Whether a member of the company sent it from the storefront.'],
                   submitted_by_id: [:string, nullable: true, comment: 'The customer who sent it.'],
                   country_code: [:string, nullable: true, enum: Spree::IsoData.country_codes, enum_type_name: 'CountryCode'], state_code: [:string, nullable: true],
                   active: :boolean, lapsed: :boolean, can_be_deleted: :boolean,
                   document_filename: [:string, nullable: true],
                   document_byte_size: ['number | null'],
                   document_url: [:string, nullable: true],
                   metadata: 'Record<string, unknown> | null'

          attributes :certificate_number, :status, :issuing_authority, :metadata,
                     issued_at: :iso8601, expires_at: :iso8601, verified_at: :iso8601,
                     created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :company, :tax_exemption_reason, :submitted_by

          one :tax_exemption_reason,
              resource: proc { Spree.api.admin_tax_exemption_reason_serializer },
              if: proc { expand?('tax_exemption_reason') }

          # The jurisdiction the certificate holds in, in the same vocabulary the
          # tax lines use.
          attributes :country_code, :state_code

          # Whether it counts right now — the status alone can't say, since a
          # verified certificate stops counting once its date passes.
          attribute :active, &:active?

          attribute :lapsed, &:lapsed?
          attribute :submitted_by_customer, &:submitted_by_customer?

          # Lets the dashboard hide a delete the model will refuse.
          attribute :can_be_deleted, &:can_be_deleted?

          attribute :document_filename do |certificate|
            certificate.document.blob&.filename&.to_s if certificate.document.attached?
          end

          attribute :document_byte_size do |certificate|
            certificate.document.blob&.byte_size if certificate.document.attached?
          end

          # Our own endpoint rather than a pre-signed URL: the controller streams
          # the bytes, so admin auth runs on every download of a confidential
          # document.
          attribute :document_url do |certificate|
            next nil unless certificate.document.attached?

            Spree::Core::Engine.routes.url_helpers.download_api_v3_admin_company_tax_exemption_certificate_path(
              company_id: certificate.company.prefixed_id, id: certificate.prefixed_id
            )
          end
        end
      end
    end
  end
end
