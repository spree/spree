module SpreeAdyen
  module MaintenanceTasks
    # Copies the PSP reference 6.0 and 6.1 kept in payment metadata to the
    # payment's external reference. The metadata stays, so a store that goes
    # back to 6.1 can still capture and refund.
    class RecordPspReferences < Spree::MaintenanceTask
      supports_dry_run

      def collection
        gateway_ids = Spree::PaymentMethod.unscoped.where(type: 'SpreeAdyen::Gateway').select(:id)
        recorded = Spree::ExternalReference.for_system(PspReference::SYSTEM).
                   where(resource_type: Spree::Payment.polymorphic_name).select(:resource_id)
        Spree::Payment.unscoped.where(payment_method_id: gateway_ids).where.not(id: recorded).order(:id)
      end

      def process(payment)
        psp_reference = payment.metadata.to_h[PspReference::LEGACY_METADATA_KEY].presence
        return tally(:without_reference) if psp_reference.nil?
        # Its order is gone, and with it the store a reference belongs to.
        return tally(:without_owner) if payment.owner.nil?
        return tally(:would_record) if dry_run?

        PspReference.record(payment, psp_reference)
        tally(:recorded)
      rescue ActiveRecord::RecordInvalid => e
        Rails.logger.warn("[spree_adyen] record_adyen_psp_references: payment #{payment.id} not recorded: #{e.message}")
        tally(:refused)
      end
    end
  end
end
