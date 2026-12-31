module Spree
  module TaxExemptionCertificates
    # Takes a certificate a member sends from the storefront. It waits for
    # staff like any other, so it exempts nothing until they accept it.
    class Submit < Spree::Workflow
      hooks :validate, :after_submit

      attr_reader :certificate

      # @param company [Spree::Company] the legal entity the certificate is for
      # @param customer [Spree::Customer] the member sending it
      # @param attributes [Hash] what the member filled in
      # @param document_signed_id [String, nil] from the certificate upload endpoint
      def perform(company:, customer:, attributes:, document_signed_id: nil)
        super

        run_hooks :validate

        # Under the company's lock, so two members sending one at once cannot
        # both take the last place, and staff closing it are not overtaken.
        ApplicationRecord.transaction do
          step :lock_company
          step :ensure_company_takes_certificates
          step :ensure_below_pending_limit
          step :create_certificate
        end

        certificate.publish_event('tax_exemption_certificate.submitted')
        run_hooks :after_submit
        success(certificate)
      end

      private

      def lock_company
        company.lock!
      end

      def ensure_company_takes_certificates
        refusal = company.tax_details_refusal
        refuse(refusal) if refusal
      end

      def ensure_below_pending_limit
        limit = Spree::TaxExemptionCertificate::MAX_PENDING_SUBMISSIONS
        return if company.tax_exemption_certificates.awaiting_review.count < limit

        refuse(:tax_exemption_certificate_limit_reached, limit: limit)
      end

      def create_certificate
        @certificate = company.tax_exemption_certificates.new(
          **whole_days(attributes.to_h.symbolize_keys), status: 'pending', submitted_by_customer: true, submitted_by: customer
        )
        ensure_dates_understood

        if document_signed_id.present?
          unless document_ours_to_attach?
            certificate.errors.add(:document, :invalid)
            failure(certificate)
          end
          certificate.document_signed_id = document_signed_id
        end

        failure(certificate) unless certificate.save
      end

      # A certificate says the day it was issued and the last day it holds, not
      # an hour, so a date alone covers that whole day where the store is.
      def whole_days(attributes)
        zone = Time.find_zone(company.store.preferred_timezone) || Time.zone
        issued_at, expires_at = attributes.values_at(:issued_at, :expires_at)

        attributes[:issued_at] = zone.parse(issued_at) if day?(issued_at)
        attributes[:expires_at] = zone.parse(expires_at).end_of_day if day?(expires_at)
        attributes
      rescue ArgumentError
        # No such day; ensure_dates_understood reports it.
        attributes
      end

      # A date that can't be read is cast to nil, and a certificate without an
      # expiry never lapses. A day past the month's end rolls into the next,
      # and a missing part is filled in from today.
      def ensure_dates_understood
        sent = attributes.to_h.symbolize_keys
        unread = %i[issued_at expires_at].select do |name|
          sent[name].present? && (certificate.public_send(name).nil? || !names_a_day?(sent[name]))
        end
        return if unread.empty?

        unread.each { |name| certificate.errors.add(name, :invalid) }
        failure(certificate)
      end

      def day?(value)
        value.is_a?(String) && names_a_day?(value) && !Date._parse(value).key?(:hour)
      end

      def names_a_day?(value)
        return true unless value.is_a?(String)

        year, month, day = Date._parse(value).values_at(:year, :mon, :mday)
        [year, month, day].all? && Date.valid_date?(year, month, day)
      rescue ArgumentError
        false
      end

      # Every link Active Storage makes carries a signed id, a product
      # image's too. Only a private upload to this store that nothing uses
      # yet may become the certificate's document.
      def document_ours_to_attach?
        blob = ActiveStorage::Blob.find_signed(document_signed_id)

        blob.present? &&
          blob.service_name == Spree.private_storage_service_name.to_s &&
          blob.store_id == company.store_id &&
          !blob.attachments.exists?
      end

      def refuse(code, **)
        failure(company, code: code.to_s, message: I18n.t("spree.#{code}", **))
      end
    end
  end
end
