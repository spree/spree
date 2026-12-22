module Spree
  module Api
    module V3
      module Admin
        # What is left to do before shoppers' AI agents can browse the store
        # and pay in it (Spree::Api::AgenticShoppingGuide).
        class AgenticShoppingController < Admin::BaseController
          scoped_resource :settings

          # GET /api/v3/admin/agentic_shopping
          def show
            authorize! :show, current_store

            guide = Spree::Api::AgenticShoppingGuide.new(current_store, refresh: ActiveModel::Type::Boolean.new.cast(params[:refresh]) || false)
            render json: Spree.api.admin_agentic_shopping_guide_serializer.new(guide).to_h
          end
        end
      end
    end
  end
end
