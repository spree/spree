module Spree
  module Api
    module V3
      # Who placed a purchase, sent only where one member reads another's: a
      # company's orders. Everywhere else the reader is the buyer, a guest or a
      # webhook endpoint, and the payload stays as it was. Serializers for staff
      # and emails drop it: they have the customer already.
      module PurchaseBuyer
        extend ActiveSupport::Concern

        included do
          typelize buyer: { nullable: true,
                            comment: 'The customer who placed it. Sent only by the company order endpoints. ' \
                                     'Null when no account holds it.' }

          one :customer, key: :buyer, resource: proc { Spree.api.order_buyer_serializer }, if: proc { params[:show_buyer] }
        end
      end
    end
  end
end
