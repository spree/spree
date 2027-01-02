module Spree
  module Companies
    # Lets a company trade: its members see its prices and can order for it.
    # Also the way back for one that was denied, suspended or closed.
    class Approve < Spree::Workflow
      hooks :validate, :after_approve

      # @param company [Spree::Company]
      def perform(company:)
        super

        run_hooks :validate

        # Decided under the lock, so two staff members acting at once cannot
        # both move the company.
        ApplicationRecord.transaction do
          step :lock_company
          step :ensure_approvable
          step :mark_active
        end

        company.publish_event('company.approved')
        run_hooks :after_approve
        success(company)
      end

      private

      def lock_company
        company.lock!
      end

      def ensure_approvable
        failure(company, :already_active) if company.active?
      end

      def mark_active
        failure(company) unless company.update(status: 'active')
      end
    end
  end
end
