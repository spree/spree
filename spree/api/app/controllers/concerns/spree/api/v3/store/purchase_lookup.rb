module Spree
  module Api
    module V3
      module Store
        # Finds what a checkout produced by any id a client holds for it.
        module PurchaseLookup
          extend ActiveSupport::Concern

          protected

          # The cart's prefixed id stays the client's stable checkout handle.
          # A plain completion leaves the order it created carrying that id
          # (Order#cart_id is unique; the order copies the cart token). A
          # checkout that reached several sellers divided into one order per
          # seller and moved the id up to the group holding them, so the same
          # handle resolves to the group — a confirmation asking what its cart
          # became is answered with the whole purchase either way, never one
          # seller's share of it.
          #
          # The group's own id resolves here too, for a client re-reading what
          # completion handed back, the way +carts#complete+ already accepts it.
          #
          # @param id [String] prefixed id of an order, its cart or its group
          # @param orders [ActiveRecord::Relation] the orders the caller may read
          # @param groups [ActiveRecord::Relation] the order groups the caller may read
          # @return [Spree::Order, Spree::OrderGroup]
          def find_purchase!(id, orders:, groups:)
            cart_pk = Spree::Cart.decode_own_prefixed_id(id)
            purchase = if cart_pk
                         orders.find_by(cart_id: cart_pk) || groups.find_by(cart_id: cart_pk)
                       else
                         orders.find_by_prefix_id(id) || groups.find_by_prefix_id(id)
                       end
            purchase || purchase_not_found!
          end

          # The caller asked for an order, so that is what the 404 names —
          # which of the two lookups ran last is the endpoint's business, and
          # `order_not_found` is the code clients already handle.
          def purchase_not_found!
            raise ActiveRecord::RecordNotFound.new(nil, Spree::Order.name)
          end
        end
      end
    end
  end
end
