module Spree
  module Api
    module V3
      module Admin
        module Customers
          # A customer's timeline and its staff comments (see {ActivityActions}).
          class ActivitiesController < BaseController
            include Spree::Api::V3::ActivityActions
          end
        end
      end
    end
  end
end
