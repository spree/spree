module Spree
  module Imports
    # Takes back what a completed import of orders, gift cards or saved cards
    # created. The import moves to `reverting` here, and a job deletes the
    # records and moves it to `reverted`. A record changed since the import
    # wrote it is kept, and listed in the import's `revert_kept`.
    class Revert < Spree::Workflow
      hooks :validate, :after_revert

      # @param import [Spree::Import]
      # @return [Spree::ServiceModule::Result] value is the import
      def perform(import:)
        super

        step :ensure_revertable
        run_hooks :validate

        ApplicationRecord.transaction do
          step :mark_reverting
          run_hooks :after_revert
        end

        step :dispatch
        success(import)
      end

      private

      def ensure_revertable
        failure(import, :import_not_revertable) unless import.class.revertable?
        failure(import, :import_not_completed) unless import.status == 'completed'
      end

      def mark_reverting
        failure(import) unless import.update(status: 'reverting', preferred_revert_kept: [])
      end

      def dispatch
        if import.preferred_inline
          Spree::Imports::RevertJob.perform_now(import.id)
        else
          Spree::Imports::RevertJob.perform_later(import.id)
        end
      end
    end
  end
end
