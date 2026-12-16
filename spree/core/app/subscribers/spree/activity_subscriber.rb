module Spree
  # Writes timelines, such as an order's, from the events records publish
  # (docs/plans/6.1-order-timeline.md). Which events count, and what each
  # records, is `Spree.activity_kinds`.
  #
  # Synchronous, so the entry exists by the time the request that made it
  # returns. An event published inside its step's transaction writes inside
  # it too, so a step that rolls back leaves nothing. The write takes its own
  # savepoint: a failure is reported and never fails the step.
  class ActivitySubscriber < Spree::Subscriber
    # Every event, because an extension can register a kind after this
    # subscriber is set up; the registry decides which ones are written.
    subscribes_to '*', async: false

    def handle(event)
      kind = Spree.activity_kinds[event.name]
      return unless kind

      # The builder reads the database too, so it runs inside the savepoint:
      # a failed query must not abort the step's own transaction.
      ApplicationRecord.transaction(requires_new: true) do
        # One entry, or several: a placement also records what checkout
        # settled, and a split checkout's payment shows on each order. A draft
        # order, say, has no timeline to show it on yet.
        entries = Array.wrap(kind.builder.call(event)).compact.select { |attributes| attributes[:subject].try(:records_activity?) }
        next if entries.empty?

        # Read once: outside the request that acted, naming the actor is a query.
        actor = event.actor
        entries.each do |attributes|
          entry_kind = attributes[:kind] || event.name
          Spree::Activity.create!(
            subject: attributes[:subject],
            order_change: attributes[:order_change],
            details: attributes[:details].presence,
            kind: entry_kind,
            category: attributes[:category] || Spree.activity_kinds[entry_kind]&.category || kind.category,
            actor: actor,
            created_at: event.created_at
          )
        end
      end
    rescue StandardError => e
      Rails.error.report(e, source: 'spree.activities', context: { event: event.name })
    end
  end
end
