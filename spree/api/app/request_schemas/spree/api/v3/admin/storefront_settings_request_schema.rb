module Spree
  module Api
    module V3
      module Admin
        # The store settings a storefront follows, accepted by both the store
        # and the storefront endpoint.
        class StorefrontSettingsRequestSchema < Spree::Api::V3::RequestSchema
          publishes 'StorefrontSettingsParams'

          attribute :storefront_access, :string,
                    choices: Spree::Channel::Gating::STOREFRONT_ACCESS,
                    description: "The store-wide default for what anonymous visitors can see. Channels fall back to it when they don't set their own."
          attribute :guest_checkout, :boolean,
                    description: 'The store-wide default for guest checkout. Channels fall back to it.'
          attribute :always_include_confirm_step, :boolean,
                    description: 'Always show a confirmation step in checkout, even when no payment method requires one.'
          attribute :company_field_enabled, :boolean, description: 'Shows a company field on address forms.'
          attribute :address_requires_phone, :boolean,
                    description: 'Makes a phone number mandatory on customer addresses.'
        end
      end
    end
  end
end
