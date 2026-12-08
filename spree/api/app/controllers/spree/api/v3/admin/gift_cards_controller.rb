module Spree
  module Api
    module V3
      module Admin
        # Admin CRUD for `Spree::GiftCard`. Scoped to the current store via
        # the model's `SingleStoreResource` include — the base controller's
        # `scope` already applies `model_class.for_store(current_store)`.
        #
        # `store` and `created_by` are auto-stamped by `build_resource` in
        # `Spree::Api::V3::ResourceController`, so create requests only need
        # to include user-facing attributes (amount, currency, expires_at,
        # optional code, optional customer_id).
        class GiftCardsController < ResourceController
          scoped_resource :gift_cards

          request_params :gift_card do |body|
            body.attribute :amount, :decimal,
              required: true, on: :create,
              example: '25.00',
              description: 'Greater than zero.'
            body.attribute :currency, :currency,
              example: 'USD',
              description: 'ISO 4217 currency code. Defaults to the store currency.'
            body.attribute :code, :string, example: 'WELCOME50', description: 'Generated when omitted.'
            body.attribute :expires_at, :date, nullable: true, example: '2030-12-31'
            # Resolved through the caller's ability by `resolve_customer`.
            body.attribute :customer_id, :id,
              nullable: true,
              permit: false,
              example: 'cus_UkLWZg9DAJ',
              description: 'The customer the card belongs to. Needs the `read_customers` permission; null detaches it.'
          end

          before_action :resolve_customer, only: [:create, :update]

          # Locked so a checkout drawing the card down cannot commit between
          # the model's used-card check and this write.
          def update
            @resource.with_lock { super }
          end

          # Spree::GiftCards::Destroy takes the card off any open cart or draft
          # order holding it, then deletes it; a refusal answers 422.
          def destroy
            result = Spree.gift_card_destroy_workflow.call(gift_card: @resource)
            return head(:no_content) if result.success?

            render_service_error(result.error, code: ERROR_CODES[:validation_error])
          end

          protected

          def collection_includes
            [line_item: :order]
          end

          def model_class
            Spree::GiftCard
          end

          def serializer_class
            Spree.api.admin_gift_card_serializer
          end

          def permitted_params
            params.permit(*permitted_attributes).tap do |attributes|
              attributes[:customer] = @customer if params.key?(:customer_id)
            end
          end

          private

          # Assigning a customer embeds their record in the response, so it is
          # a read of customers: the caller must hold that permission, and the
          # customer is resolved through their ability — never a raw id the
          # model would look up across every customer.
          def resolve_customer
            return unless params.key?(:customer_id)
            return @customer = nil if params[:customer_id].blank?

            return render_missing_permission('read_customers') unless holds_permission?('read_customers')

            @customer = current_store.customers.
                        accessible_by(current_ability, :show).
                        find_by_prefix_id!(params[:customer_id])
          end
        end
      end
    end
  end
end
