module Spree
  module Api
    module V3
      module Seller
        # The signed-in seller: who they are, which sellers they act for, and
        # what they may do on the selected one.
        #
        # Structurally exempt from seller scoping — this is what tells the
        # panel which X-Spree-Seller-Id to send, so it has to answer before one
        # is chosen. Sending the header still narrows `permission_keys` to that
        # seller.
        class MeController < Seller::BaseController
          include Spree::Api::V3::PermissionSerialization

          skip_scope_check!
          skip_before_action :set_current_seller_context
          before_action :require_current_user!

          request_params 'AccountUpdateParams' do |body|
            body.attribute :first_name, :string, example: 'Ada'
            body.attribute :last_name, :string, example: 'Lovelace'
            body.attribute :selected_locale, :locale,
              example: 'de',
              description: "The panel's display language, as a code the panel ships."
            body.attribute :avatar_signed_id, :string,
              nullable: true,
              description: 'A `signed_id` from `POST /files` to set the photo, or `null` to remove it. Omit to leave the current one alone.'
          end

          def show
            render json: me_response
          end

          # Self-service update of the signed-in person's own account — the
          # name and photo their team sees, and the panel's language. It
          # operates on `current_user` directly, so it needs no per-record
          # authorization, and no seller role either: this is theirs whichever
          # seller they are acting for.
          #
          # Distinct from PATCH /profile, which writes the seller business.
          # `avatar_signed_id` takes a signed id from POST /files to set the
          # photo, or `null` to remove it.
          def update
            if current_user.update(permitted_params)
              render json: me_response
            else
              render_validation_error(current_user.errors)
            end
          end

          private

          def permitted_params
            params.permit(*declared_permitted_attributes)
          end

          def me_response
            {
              user: Spree.api.seller_account_serializer.new(current_user, params: serializer_params).to_h,
              sellers: serialized_sellers,
              # The marketplace's own settings that shape what the panel lets a
              # seller do, read before any seller is chosen since there is one
              # store per installation.
              store: Spree.api.seller_store_serializer.new(serializer_params[:store], params: serializer_params).to_h,
              # Both shapes, exactly as the admin `/me`: the panel's `<Can>`
              # reads CanCanCan rules, the key gate reads keys. Sending only
              # keys left `<Can>` answering false for everything on the seller
              # panel — silently, since nothing gated on it yet.
              permissions: serialize_permissions(seller_ability),
              permission_keys: serialize_permission_keys(seller_ability)
            }
          end

          def serialized_sellers
            params = serializer_params.merge(owned_seller_ids: owned_seller_ids)

            current_user.sellers.distinct.includes(:store, logo_attachment: :blob, square_logo_attachment: :blob).map do |seller|
              Spree.api.seller_membership_serializer.new(seller, params: params).to_h
            end
          end

          def owned_seller_ids
            current_user.spree_roles.where(resource_type: 'Spree::Seller').select(&:owner?).map(&:resource_id).to_set
          end

          # Empty until a seller is named: capability is per seller, so there is
          # no meaningful answer spanning all of them. A bare ability (no
          # resource) serializes to nothing rather than raising, so the panel
          # can call `/me` before choosing a seller. Deliberately the core
          # class, not `Spree.ability_class`: a custom ability may add rules
          # after `super`, and those must not leak into the no-seller answer.
          def seller_ability
            return Spree::Ability.new(nil) if current_seller.nil?

            current_ability
          end

          def serializer_params
            { store: current_store || current_user.sellers.first&.store }
          end

          def require_current_user!
            return true if current_user

            render_error(
              code: ErrorHandler::ERROR_CODES[:record_not_found],
              message: I18n.t('spree.me_no_current_user'),
              status: :not_found
            )
            false
          end
        end
      end
    end
  end
end
