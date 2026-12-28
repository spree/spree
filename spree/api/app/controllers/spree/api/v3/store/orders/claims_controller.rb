module Spree
  module Api
    module V3
      module Store
        module Orders
          # Customer self-service claims — reporting a damaged, missing or
          # wrong item. Approving, denying and resolving are the merchant's,
          # through the Admin API.
          #
          # Whether a customer may file a claim is store policy and belongs in
          # a `claims.create.validate` hook rather than here.
          class ClaimsController < Store::ResourceController
            renders_receipts!

            accepts_customer_grant 'dev.ucp.shopping.order:read', only: %i[index show]
            accepts_customer_grant 'dev.ucp.shopping.order:manage', only: :create

            request_params 'CreateClaimParams', action: :create do |body|
              body.attribute :items, :array, required: true do |item|
                item.attribute :line_item_id, :id, required: true
                item.attribute :quantity, :integer, required: true
                item.attribute :description, :string, description: 'What is wrong with the item.'
              end
              body.attribute :reason_id, :id, description: "One of the store's claim reasons."
              body.attribute :memo, :string
            end

            def create
              result = Spree.claim_create_workflow.call(
                order: @parent,
                items: items_for_create,
                reason: reason_for_create,
                memo: create_params[:memo]
              )

              render_result(result, status: :created)
            end

            protected

            def model_class
              Spree::Claim
            end

            def serializer_class
              Spree.api.claim_serializer
            end

            def scope
              @parent.claims.order(created_at: :desc)
            end

            def collection_includes
              [{ claim_line_items: :variant }]
            end

            def set_parent
              cart_pk = Spree::Cart.decode_own_prefixed_id(params[:order_id])
              @parent = if cart_pk
                          order_scope.find_by!(cart_id: cart_pk)
                        else
                          order_scope.find_by_prefix_id!(params[:order_id])
                        end
            end

            # Authorization is the parent order's — see the returns
            # controller for why a second record-level check is wrong here.
            def set_resource
              @resource = find_resource
            end

            def order_scope
              storefront_access_policy.scope(current_store.orders.complete, token: order_token)
            end

            def create_params
              @create_params ||= params.permit(*declared_permitted_attributes)
            end

            private

            def items_for_create
              Array(create_params[:items]).map do |item|
                {
                  line_item: @parent.line_items.find_by_prefix_id!(item[:line_item_id]),
                  quantity: item[:quantity].to_i,
                  description: item[:description]
                }
              end
            end

            # Read through the store so a reason belonging to another store
            # 404s rather than being silently attached.
            def reason_for_create
              return nil if create_params[:reason_id].blank?

              current_store.claim_reasons.find_by_prefix_id!(create_params[:reason_id])
            end
          end
        end
      end
    end
  end
end
