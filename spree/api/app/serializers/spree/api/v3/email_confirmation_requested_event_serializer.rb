module Spree
  module Api
    module V3
      # The event shape for `customer.email_confirmation_requested`: what a
      # storefront needs to email the confirmation link itself.
      # `confirmation_token` is a live credential, so the event reaches only
      # endpoints that name it.
      class EmailConfirmationRequestedEventSerializer < BaseSerializer
        typelize email: :string, confirmation_token: :string, store_id: :string

        attributes :email

        attribute :confirmation_token do
          params[:confirmation_token]
        end

        attribute :store_id do
          params[:store].prefixed_id
        end
      end
    end
  end
end
