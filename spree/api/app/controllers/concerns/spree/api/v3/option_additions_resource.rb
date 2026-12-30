module Spree
  module Api
    module V3
      # Adds one option type or value to the store's shared list, for the
      # variants builder: a new name answers 201, a name that already exists
      # answers 200 with that record, unchanged. Only adds, so a payload never
      # renames, reorders or deletes anything (docs/plans/6.2-seller-permissions.md).
      module OptionAdditionsResource
        extend ActiveSupport::Concern

        def create
          authorize!(:create, model_class)

          record, created = add_option
          render json: serialize_resource(record), status: created ? :created : :ok
        rescue ActiveRecord::RecordInvalid => e
          render_validation_error(e.record.errors)
        end

        protected

        # @return [Array(ActiveRecord::Base, Boolean)] the record, and whether it is new
        def add_option
          raise NotImplementedError
        end

        def option_additions
          @option_additions ||= Spree::OptionAdditions.new(store: current_store, seller: option_additions_seller)
        end

        # The seller adding, or nil when staff add.
        def option_additions_seller
          raise NotImplementedError
        end

        def addition_params
          params.permit(*permitted_attributes).to_h.symbolize_keys
        end
      end
    end
  end
end
