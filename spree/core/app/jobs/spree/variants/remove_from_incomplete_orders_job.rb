module Spree
  module Variants
    class RemoveFromIncompleteOrdersJob < Spree::BaseJob
      queue_as Spree.queues.variants

      # Deleting a store rolls back when one of its records refuses; run then,
      # the job would take variants that are still on sale out of open carts.
      self.enqueue_after_transaction_commit = true

      def perform(variant)
        Spree::Variants::RemoveLineItems.call(variant: variant)
      end
    end
  end
end
