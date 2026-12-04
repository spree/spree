module Spree
  module Stores
    module Setup
      extend ActiveSupport::Concern

      # The evaluated Getting Started checklist for this store, in display
      # order — what the Admin API serializes and every other setup method
      # derives from. Memoized per instance: the dashboard evaluates the
      # checklist several times per render (sidebar badge, progress bar, task
      # list) and each done-check costs a query.
      #
      # @return [Array<Spree::SetupTask>]
      def setup_tasks
        return [] if deleted?

        @setup_tasks ||= Spree.store_setup_tasks.for(self).map do |definition|
          Spree::SetupTask.new(name: definition.key.to_s, done: definition.done?(self))
        end
      end

      # Drop the memoized checklist with the rest of the instance's state, so
      # a mutate-then-rerender flow (e.g. a Turbo Stream update) can re-read
      # completion within one request.
      def reload(options = nil)
        @setup_tasks = nil
        super
      end

      def setup_task_done?(task)
        setup_tasks.find { |t| t.name == task.to_s }&.done
      end

      def setup_tasks_list
        setup_tasks.map { |task| task.name.to_sym }
      end

      def setup_tasks_total
        setup_tasks.size
      end

      def setup_tasks_done
        setup_tasks.count(&:done)
      end

      def setup_completed?
        setup_tasks_done == setup_tasks_total
      end

      def setup_percentage
        return 0 if setup_tasks_total.zero?

        (setup_tasks_done / setup_tasks_total.to_f * 100).to_i
      end

      # Payments count as set up only once customers can actually pay at
      # storefront checkout: admin-only (back_end) methods and store credit
      # don't complete the task.
      #
      # @return [Boolean]
      def payment_method_setup?
        payment_methods.active.storefront_visible.where.not(type: Spree::PaymentMethod::StoreCredit.to_s).any?
      end

      # A storefront counts as set up once the merchant has saved the storefront
      # URL (entered manually or backfilled by the Vercel callback).
      def storefront_setup?
        preferred_storefront_url.present?
      end

      # Whether the store's default business entity can issue an invoice: the
      # company details invoices print are the merchant's to enter, never
      # guessed (docs/plans/6.1-invoices-and-receipts.md).
      #
      # @return [Boolean]
      def business_entity_setup?
        default_business_entity&.can_issue?('invoice') || false
      end

      # Whether the store has a postable address to ship from and receive
      # returns at. Read off the location returns route to rather than the
      # store: the store's own `address` is a free-text blob for the email
      # footer, while carriers need the structured columns a location carries.
      #
      # @return [Boolean]
      def address_setup?
        primary_location&.postable?
      end
    end
  end
end
