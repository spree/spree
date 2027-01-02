module Spree
  module Companies
    # Ends business with a company while keeping its record and orders. It
    # stops trading as a suspended one does; the status says the store does not
    # expect it back. Reversible through Spree::Companies::Approve.
    class Close < Spree::Workflow
      hooks :validate, :after_close

      # @param company [Spree::Company]
      def perform(company:)
        super

        run_hooks :validate

        # Decided under the lock, so two staff members acting at once cannot
        # both move the company.
        ApplicationRecord.transaction do
          step :lock_company
          step :ensure_closable
          step :mark_closed
        end

        company.publish_event('company.closed')
        run_hooks :after_close
        success(company)
      end

      private

      def lock_company
        company.lock!
      end

      def ensure_closable
        failure(company, :already_closed) if company.closed?
        failure(company, :only_active_or_suspended_companies_can_be_closed) unless company.active? || company.suspended?
      end

      def mark_closed
        failure(company) unless company.update(status: 'closed')
      end
    end
  end
end
