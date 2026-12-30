module Spree
  module Api
    module V3
      module Admin
        module Products
          class PublicationsController < ResourceController
            include Spree::Api::V3::Admin::ChannelPublications

            publications_of :products
          end
        end
      end
    end
  end
end
