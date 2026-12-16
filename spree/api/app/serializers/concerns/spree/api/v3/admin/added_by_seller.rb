module Spree
  module Api
    module V3
      module Admin
        # Who added an option type or value to the marketplace's shared list,
        # null for staff. Staff only: one seller must not learn what another
        # added. The id comes off the column, so variant payloads embedding
        # values cost no query; the name needs `expand=added_by_seller`.
        module AddedBySeller
          extend ActiveSupport::Concern

          included do
            typelize added_by_seller_id: [:string, nullable: true],
                     added_by_seller_name: [:string, optional: true, nullable: true, comment: 'With `expand=added_by_seller`']

            attribute :added_by_seller_id do |record|
              Spree::Seller.prefixed_id_for(record.added_by_seller_id)
            end
            attribute :added_by_seller_name, if: proc { expand?('added_by_seller') } do |record|
              record.added_by_seller&.name
            end
          end
        end
      end
    end
  end
end
