module Spree
  module TaxExemptionCertificates
    # Turns down a certificate waiting for review, or withdraws one that was
    # accepted. It stops exempting new orders and stays on file.
    class Revoke < Spree::Workflow
      hooks :validate, :after_revoke

      # @param certificate [Spree::TaxExemptionCertificate]
      def perform(certificate:)
        super

        run_hooks :validate

        ApplicationRecord.transaction do
          step :lock_certificate
          @already_revoked = certificate.revoked?
          step :mark_revoked unless @already_revoked
        end
        return success(certificate) if @already_revoked

        run_hooks :after_revoke
        certificate.publish_event('tax_exemption_certificate.revoked')
        success(certificate.reload)
      end

      private

      def lock_certificate
        certificate.lock!
      end

      def mark_revoked
        failure(certificate) unless certificate.update(status: 'revoked')
      end
    end
  end
end
