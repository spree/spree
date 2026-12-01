module Spree
  module Api
    module V3
      module Admin
        # Admin-only — credentials never have a storefront surface. Secrets
        # are `:password` preferences, masked by `serialized_preferences`.
        class IntegrationSerializer < V3::BaseSerializer
          typelize type: [:string, comment: 'Integration type, registered by the provider gem that owns it (for example the EasyPost provider). Core ships none.'],
                   name: :string,
                   group: [:string, nullable: true],
                   active: :boolean,
                   preferences: 'Record<string, unknown>',
                   call_log_count: [:number, nullable: true, optional: true,
                                             comment: 'Calls in its call log; null when its type keeps none. Only when one integration is fetched'],
                   failed_call_log_count: [:number, nullable: true, optional: true,
                                                    comment: 'Logged calls the service refused or nothing answered; null when its type keeps none. ' \
                                                             'Only when one integration is fetched']

          attributes :name, :active,
                     created_at: :iso8601, updated_at: :iso8601

          attribute :type do |integration|
            integration.class.api_type
          end

          attribute :group do |integration|
            integration.class.integration_group
          end

          attribute :preferences, &:serialized_preferences

          # Two counts per record, so only for one integration, never a list.
          attribute :call_log_count, if: proc { params[:with_call_log_counts] } do |integration|
            integration.logs.count if integration.class.call_log?
          end

          attribute :failed_call_log_count, if: proc { params[:with_call_log_counts] } do |integration|
            integration.logs.failed.count if integration.class.call_log?
          end
        end
      end
    end
  end
end
