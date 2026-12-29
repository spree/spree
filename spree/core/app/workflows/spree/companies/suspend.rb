module Spree
  module Companies
    # Stops an active company, and every company below it, from seeing prices
    # and ordering. Placed orders stay as they are. Reversible through
    # Spree::Companies::Approve.
    class Suspend < Spree::Workflow
      hooks :validate, :after_suspend

      # @param company [Spree::Company]
      def perform(company:)
        super

        run_hooks :validate

        # Decided under the lock, so two staff members acting at once cannot
        # both move the company.
        ApplicationRecord.transaction do
          step :lock_company
          step :ensure_suspendable
          step :mark_suspended
        end

        company.publish_event('company.suspended')
        run_hooks :after_suspend
        success(company)
      end

      private

      def lock_company
        company.lock!
      end

      def ensure_suspendable
        failure(company, :already_suspended) if company.suspended?
        failure(company, :only_active_companies_can_be_suspended) unless company.active?
      end

      def mark_suspended
        failure(company) unless company.update(status: 'suspended')
      end
    end
  end
end
