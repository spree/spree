module Spree
  module Api
    module V3
      module Admin
        module Orders
          class GiftCardsController < BaseController
            scoped_resource :gift_cards, also: :orders

            skip_before_action :set_resource, raise: false

            request_params 'GiftCardApplyParams' do |body|
              body.attribute :code, :string,
                required: true,
                description: 'The gift card code; matched case-insensitively.'
            end

            # POST /api/v3/admin/orders/:order_id/gift_cards
            def create
              # Before the lookup, so a refused caller cannot tell a live code
              # from an expired, redeemed or unknown one.
              authorize!(:update, Spree::GiftCard)

              with_order_lock do
                gift_card = find_gift_card!
                return unless gift_card

                result = @parent.apply_gift_card(gift_card)

                if result.success?
                  render json: serializer_class.new(gift_card, params: serializer_params).to_h, status: :created
                else
                  render_service_error(result.error)
                end
              end
            end

            # DELETE /api/v3/admin/orders/:order_id/gift_cards/:id
            def destroy
              with_order_lock do
                # Under the lock, so the card checked is the card removed.
                authorize!(:update, @parent.gift_card) if @parent.gift_card
                result = @parent.remove_gift_card

                if result.success?
                  head :no_content
                else
                  render_service_error(result.error)
                end
              end
            end

            protected

            def model_class
              Spree::GiftCard
            end

            def serializer_class
              Spree.api.admin_gift_card_serializer
            end

            private

            def find_gift_card!
              gift_card = current_store.gift_cards.find_by(code: params[:code]&.downcase)

              if gift_card.nil?
                render_error(code: ERROR_CODES[:gift_card_not_found], message: I18n.t('spree.gift_card_not_found'), status: :not_found)
                return
              end

              # Before the card's state, so a caller who may not use this card
              # cannot learn whether it is expired or redeemed.
              authorize!(:update, gift_card)

              if gift_card.expired?
                render_error(code: ERROR_CODES[:gift_card_expired], message: I18n.t('spree.gift_card_expired'), status: :unprocessable_content)
                return
              end

              if gift_card.redeemed?
                render_error(code: ERROR_CODES[:gift_card_already_redeemed], message: I18n.t('spree.gift_card_already_redeemed'), status: :unprocessable_content)
                return
              end

              gift_card
            end
          end
        end
      end
    end
  end
end
