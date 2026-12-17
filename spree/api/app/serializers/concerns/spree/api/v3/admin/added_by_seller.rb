module Spree
  module Api
    module V3
      module Admin
        # Which seller added an option type or value to the marketplace's
        # shared list, null for staff. Staff only: one seller must not learn
        # what another added. The id comes off the column, so variant payloads
        # embedding values cost no query.
        module AddedBySeller
          extend ActiveSupport::Concern

          included do
            typelize added_by_seller_id: [:string, nullable: true],
                     added_by_seller: ['Seller', optional: true, nullable: true]

            attribute :added_by_seller_id do |record|
              Spree::Seller.prefixed_id_for(record.added_by_seller_id)
            end

            one :added_by_seller,
                resource: proc { Spree.api.admin_seller_serializer },
                if: proc { expand?('added_by_seller') }
          end
        end
      end
    end
  end
end
