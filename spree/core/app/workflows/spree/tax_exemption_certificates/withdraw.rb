module Spree
  module TaxExemptionCertificates
    # Takes back a certificate a member sent, before staff decide on it. It is
    # removed with its document: nobody relied on it.
    class Withdraw < Spree::Workflow
      hooks :validate, :after_withdraw

      # @param certificate [Spree::TaxExemptionCertificate]
      def perform(certificate:)
        super

        run_hooks :validate

        # Under the lock verifying takes, so a certificate is either accepted
        # or gone, never both.
        ApplicationRecord.transaction do
          step :lock_certificate
          step :ensure_withdrawable
          step :remove_certificate
        end

        run_hooks :after_withdraw
        success(certificate)
      end

      private

      def lock_certificate
        certificate.lock!
      end

      def ensure_withdrawable
        return if certificate.withdrawable?

        failure(certificate, code: 'tax_exemption_certificate_not_withdrawable',
                             message: I18n.t('spree.tax_exemption_certificate_not_withdrawable'))
      end

      def remove_certificate
        certificate.destroy!
      end
    end
  end
end
