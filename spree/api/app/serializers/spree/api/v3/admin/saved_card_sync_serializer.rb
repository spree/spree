module Spree
  module Api
    module V3
      module Admin
        # Admin API serializer for {Spree::SavedCardSync}: the record a client
        # polls after starting "Link saved cards", and the report of what the
        # run linked. Admin-only: nothing about it is customer-facing.
        class SavedCardSyncSerializer < BaseSerializer
          typelize status: [:string, enum: Spree::SavedCardSync.statuses, enum_type_name: 'SavedCardSyncStatus'],
                   payment_method_id: :string,
                   since: [:string, nullable: true],
                   matched_customers_count: [:number, comment: 'Provider customers matched to a Spree customer by email'],
                   linked_cards_count: [:number, comment: 'Cards linked by this run'],
                   skipped_cards_count: [:number, comment: "Cards already linked, removed by the customer, or another customer's"],
                   unmatched_customers_count: [
                     :number,
                     comment: 'Provider customers not linked: no Spree customer has their email, or the account with it ' \
                              'signed up after the provider customer was created'
                   ],
                   error_message: [:string, nullable: true, comment: "The provider's own words when the run failed"],
                   started_at: [:string, nullable: true],
                   completed_at: [:string, nullable: true]

          typelize({ email: [:string, nullable: true], profile_id: :string,
                     reason: "'no_customer' | 'unverified_account'" },
                   multi: true, comment: "Unmatched provider customers, at most #{Spree::SavedCardSync::UNMATCHED_CUSTOMERS_LIMIT}")
          attribute :unmatched_customers do |sync|
            Array(sync.unmatched_customers)
          end

          attributes :status, :matched_customers_count, :linked_cards_count, :skipped_cards_count,
                     :unmatched_customers_count, :error_message,
                     since: :iso8601, started_at: :iso8601, completed_at: :iso8601,
                     created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :payment_method
        end
      end
    end
  end
end
