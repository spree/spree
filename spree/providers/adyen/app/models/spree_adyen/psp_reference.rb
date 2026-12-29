module SpreeAdyen
  # The id Adyen knows an authorised payment by, kept as the payment's external
  # reference under +adyen+. A capture, cancel or refund names it.
  module PspReference
    SYSTEM = 'adyen'.freeze
    # Where 6.0 and 6.1 kept it. Read only until the
    # record_adyen_psp_references upgrade step has run; removed in 6.5.
    LEGACY_METADATA_KEY = 'adyen_psp_reference'.freeze

    class << self
      # Reads the association rather than querying it, so a list that preloads
      # it costs no query per payment and an unsaved payment answers too.
      #
      # @param payment [Spree::Payment]
      # @return [String, nil]
      def of(payment)
        payment.external_references.detect { |reference| reference.system == SYSTEM }&.external_id ||
          charged(payment) || legacy(payment)
      end

      # An unsaved payment gets the reference when it is saved.
      #
      # @param payment [Spree::Payment]
      # @param psp_reference [String, nil]
      def record(payment, psp_reference)
        return if psp_reference.blank?
        return payment.set_external_id(SYSTEM, psp_reference) if payment.persisted?

        payment.external_references.build(system: SYSTEM, external_id: psp_reference, store: payment.store)
      end

      # @param payments [ActiveRecord::Relation<Spree::Payment>]
      # @param psp_reference [String, nil]
      # @return [Spree::Payment, nil]
      def find_payment(payments, psp_reference)
        return if psp_reference.blank?

        payments.with_external_id(SYSTEM, psp_reference).first ||
          payments.where(response_code: psp_reference).find { |payment| charged(payment) } ||
          find_legacy_payment(payments, psp_reference)
      end

      private

      # A saved card charged with no session has the reference as its response
      # code too, so a charge whose external reference could not be saved can
      # still be captured, cancelled and refunded.
      def charged(payment)
        payment.response_code.presence if payment.metadata.to_h.key?(Gateway::SavedCardCharges::CHARGE_SENT)
      end

      def legacy(payment)
        psp_reference = payment.metadata.to_h[LEGACY_METADATA_KEY].presence
        warn_legacy if psp_reference
        psp_reference
      end

      # Compared in Ruby: no JSON queries. Callers pass only payments waiting on Adyen.
      def find_legacy_payment(payments, psp_reference)
        id, = payments.pluck(:id, :metadata).find { |_id, metadata| metadata&.dig(LEGACY_METADATA_KEY) == psp_reference }
        return if id.nil?

        warn_legacy
        payments.find(id)
      end

      def warn_legacy
        Spree::Deprecation.warn(
          'Reading an Adyen PSP reference from payment metadata is deprecated and will be removed in Spree 6.5. ' \
          'Run the record_adyen_psp_references upgrade step (`spree upgrade`) to move them to external references.'
        )
      end
    end
  end
end
