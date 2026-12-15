module Spree
  module Imports
    # Runs the file scan (`Spree::Import#scan_class`) and stores its result on
    # the import. A newer scan replaces one in flight: each run carries a
    # token, and a run whose token is no longer the import's writes nothing.
    class ScanJob < Spree::Imports::BaseJob
      # Started from inside the mapping workflows' transactions; run before
      # they commit, the job would read the previous token and write nothing.
      self.enqueue_after_transaction_commit = true

      # Marks the import's scan as running and enqueues it. Inline imports
      # (seeds, rake tasks) show no preflight, so they skip the scan.
      #
      # @param import [Spree::Import]
      def self.start(import)
        return if import.preferred_inline || !import.attachment.attached?

        token = SecureRandom.hex(8)
        import.update_columns(scan: { 'status' => 'running', 'token' => token }, updated_at: Time.current)
        perform_later(import.id, token)
      end

      def perform(import_id, token)
        import = Spree::Import.find_by(id: import_id)
        return unless current?(import, token)

        Spree::Current.store = import.store
        result = import.scan_class.new(import).call
        write(import, token, result)
      rescue *TRANSIENT_ERRORS, ActiveRecord::RecordNotFound
        raise
      rescue ::CSV::MalformedCSVError, EncodingError => e
        write(import, token, { 'status' => 'failed', 'error' => e.message })
      rescue StandardError => e
        # Anything else would leave the scan `running` for good.
        Rails.error.report(e, handled: true, context: { import_id: import_id }, source: 'spree.core')
        write(import, token, { 'status' => 'failed', 'error' => I18n.t('spree.import_scan_failed') })
      end

      private

      def current?(import, token)
        import.present? && import.reload.status == 'mapping' && import.scan.to_h['token'] == token
      end

      def write(import, token, result)
        return unless current?(import, token)

        import.update_columns(scan: result.merge('token' => token), updated_at: Time.current)
      end
    end
  end
end
