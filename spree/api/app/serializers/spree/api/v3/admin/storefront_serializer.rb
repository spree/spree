module Spree
  module Api
    module V3
      module Admin
        # The store's storefront and how it is doing ({Spree::Api::Storefront}).
        class StorefrontSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize storefront_url: [:string, nullable: true, comment: 'The address customers shop at'],
                   status: [:string, enum: Spree::Api::Storefront::STATUSES,
                                     comment: 'Whether the storefront is connected and clears its cache when the catalog changes'],
                   checked_at: [:string, nullable: true, comment: 'When the storefront last answered, or failed to'],
                   key_id: [:string, nullable: true, comment: 'Names the current sync key without revealing it. Changes with the key.'],
                   sync_error: [:string, nullable: true, comment: 'Why storefront sync could not be turned on. Only in the answer to an update.'],
                   secret_key: [:string, nullable: true,
                                         comment: "The storefront's `SPREE_WEBHOOK_SECRET`. Only in the answer that creates or renews it."]

          typelize storefront_access: [:string, enum: Spree::Channel::Gating::STOREFRONT_ACCESS, enum_type_name: 'StorefrontAccess'],
                   guest_checkout: :boolean, company_registration: :boolean,
                   auto_approve_companies: :boolean, require_customer_email_confirmation: :boolean, seller_pages: :boolean,
                   always_include_confirm_step: :boolean,
                   company_field_enabled: :boolean, address_requires_phone: :boolean

          attributes :storefront_url, :status, :key_id, :secret_key,
                     :storefront_access, :guest_checkout, :company_registration, :auto_approve_companies,
                     :require_customer_email_confirmation, :seller_pages,
                     :always_include_confirm_step, :company_field_enabled, :address_requires_phone,
                     checked_at: :iso8601

          attribute(:sync_error) { params[:sync_error] }
        end
      end
    end
  end
end
