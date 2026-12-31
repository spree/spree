module Spree
  module Api
    module V3
      # An exemption certificate as the company's members see it: what it says
      # and where it stands. Who verified it and staff's own files stay with
      # the store.
      class TaxExemptionCertificateSerializer < BaseSerializer
        typelize certificate_number: :string,
                 status: [:string, enum: Spree::TaxExemptionCertificate.statuses, enum_type_name: 'TaxExemptionCertificateStatus'],
                 active: [:boolean, comment: 'Whether it exempts orders now: accepted and not past its expiry.'],
                 lapsed: [:boolean, comment: 'Whether its expiry has passed.'],
                 withdrawable: [:boolean, comment: 'Whether members can still take it back.'],
                 submitted_by_customer: [:boolean, comment: 'Whether a member sent it. False for one the store added.'],
                 company_id: :string,
                 tax_exemption_reason_id: [:string, nullable: true],
                 tax_exemption_reason_name: [:string, nullable: true],
                 country_code: [:string, nullable: true, enum: Spree::IsoData.country_codes, enum_type_name: 'CountryCode'],
                 state_code: [:string, nullable: true],
                 issuing_authority: [:string, nullable: true],
                 issued_at: [:string, nullable: true, comment: 'In the store\'s time zone.'],
                 expires_at: [:string, nullable: true, comment: 'In the store\'s time zone, so its date is the last day the certificate holds.'],
                 document_filename: [:string, nullable: true, comment: 'The file a member sent with it.'],
                 document_url: [:string, nullable: true, comment: 'Where members who may change the company\'s details download it.']

        attributes :certificate_number, :status, :country_code, :state_code, :issuing_authority,
                   created_at: :iso8601, updated_at: :iso8601

        prefixed_id_attributes :company, :tax_exemption_reason

        attribute(:issued_at) { |certificate| in_store_zone(certificate.issued_at, certificate) }
        attribute(:expires_at) { |certificate| in_store_zone(certificate.expires_at, certificate) }

        attribute(:active, &:active?)
        attribute(:lapsed, &:lapsed?)
        attribute(:withdrawable, &:withdrawable?)
        attribute(:submitted_by_customer, &:submitted_by_customer?)

        attribute :tax_exemption_reason_name do |certificate|
          certificate.tax_exemption_reason&.name
        end

        attribute :document_filename do |certificate|
          certificate.document.filename.to_s if member_document?(certificate)
        end

        attribute :document_url do |certificate|
          next unless member_document?(certificate)

          Spree::Core::Engine.routes.url_helpers.download_api_v3_store_company_tax_exemption_certificate_path(
            company_id: certificate.company.prefixed_id, id: certificate.prefixed_id
          )
        end

        private

        def in_store_zone(time, certificate)
          time&.in_time_zone(Time.find_zone(certificate.company.store.preferred_timezone) || Time.zone)&.iso8601
        end

        def member_document?(certificate)
          certificate.submitted_by_customer? && certificate.document.attached?
        end
      end
    end
  end
end
