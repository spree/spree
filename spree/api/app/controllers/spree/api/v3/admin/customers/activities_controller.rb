module Spree
  module Api
    module V3
      module Admin
        module Customers
          # A customer's timeline and its staff comments (see {ActivityActions}).
          class ActivitiesController < BaseController
            include Spree::Api::V3::ActivityActions

            # Entries about store credit and gift cards copy what those records
            # hold, so only callers who may read the records see them.
            GUARDED_CATEGORIES = { 'store_credit' => 'read_store_credits', 'gift_cards' => 'read_gift_cards' }.freeze

            protected

            def scope
              hidden = GUARDED_CATEGORIES.reject { |_category, permission| holds_permission?(permission) }.keys
              hidden.any? ? super.where.not(category: hidden) : super
            end
          end
        end
      end
    end
  end
end
