module Spree
  module Api
    module V3
      # An application a customer connected to their account. The token itself
      # is a credential and is never serialized.
      class OauthGrantSerializer < BaseSerializer
        typelize client_name: :string,
                 client_id: [:string, comment: "The application's client id. An address when the store never registered it"],
                 scopes: [:string, multi: true]

        attributes created_at: :iso8601

        attribute :client_name do |token|
          token.application.name
        end

        attribute :client_id do |token|
          token.application.uid
        end

        attribute :scopes do |token|
          token.scopes.to_a
        end
      end
    end
  end
end
