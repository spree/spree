module Spree
  module Companies
    # Turns down a company waiting for approval. One already trading is
    # suspended or closed instead.
    class Deny < Spree::Workflow
      hooks :validate, :after_deny

      # @param company [Spree::Company]
      def perform(company:)
        super

        run_hooks :validate

        # Decided under the lock, so two staff members acting at once cannot
        # both move the company.
        ApplicationRecord.transaction do
          step :lock_company
          step :ensure_deniable
          step :mark_denied
        end

        company.publish_event('company.denied')
        run_hooks :after_deny
        success(company)
      end

      private

      def lock_company
        company.lock!
      end

      def ensure_deniable
        failure(company, :already_denied) if company.denied?
        failure(company, :only_pending_companies_can_be_denied) unless company.pending?
      end

      def mark_denied
        failure(company) unless company.update(status: 'denied')
      end
    end
  end
end
