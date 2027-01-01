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
                    description: 'The store-wide default for what visitors can see. Under company_required, signed-in buyers without an ' \
                                 "active company also get no prices or checkout. Channels fall back to it when they don't set their own."
          attribute :guest_checkout, :boolean,
                    description: 'The store-wide default for guest checkout. Channels fall back to it.'
          attribute :company_registration, :boolean,
                    description: 'Whether customers can register a company on the storefront. Off by default. Companies staff ' \
                                 'create and company invitations work either way.'
          attribute :auto_approve_companies, :boolean,
                    description: 'Whether a company a customer registers is active right away. When false, the default, it stays ' \
                                 '`pending`, with no prices or orders of its own, until staff approve it.'
          attribute :require_customer_email_confirmation, :boolean,
                    description: 'Whether customers have to confirm their email address before they can sign in with a password. ' \
                                 'Off by default. Accounts created before it was turned on are not asked. A company a customer ' \
                                 'registers has no prices or orders until they confirm their address, whatever this says.'
          attribute :seller_pages, :boolean,
                    description: 'Whether the storefront shows sellers: a directory, seller profiles and "Sold by" links. Off by ' \
                                 'default. It only decides what the storefront displays: sellers, their orders and payouts, and ' \
                                 'the Store API seller endpoints work either way.'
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
