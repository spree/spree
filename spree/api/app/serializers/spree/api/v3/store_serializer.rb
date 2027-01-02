module Spree
  module Api
    module V3
      # The current store's public identity, branding and default SEO metadata,
      # in the request's locale. Missing translations fall back to the store's
      # default locale.
      class StoreSerializer < BaseSerializer
        typelize name: :string,
                 seo_title: [:string, nullable: true],
                 meta_description: [:string, nullable: true],
                 meta_keywords: [:string, nullable: true],
                 logo_url: [:string, nullable: true],
                 facebook: [:string, nullable: true, comment: 'Facebook page, as entered by the merchant: a handle or a full URL.'],
                 twitter: [:string, nullable: true, comment: 'X (Twitter) account, as entered by the merchant: a handle or a full URL.'],
                 instagram: [:string, nullable: true, comment: 'Instagram account, as entered by the merchant: a handle or a full URL.'],
                 customer_support_email: [:string, nullable: true],
                 storefront_url: [:string, nullable: true,
                                           comment: 'Where shoppers buy from this store, as the merchant set it. Null when it is not set.'],
                 company_registration: [:boolean, comment: 'Whether customers can register a company with this store.'],
                 seller_pages: [:boolean, comment: 'Whether the storefront shows sellers: a directory, profiles and "Sold by" links.'],
                 server_side_key: [:boolean, optional: true,
                                             comment: 'Whether the request\'s publishable key is a server-side one, which may report ' \
                                                      'the shopper\'s address in X-Spree-Buyer-IP. Only on GET /store.']

        attributes :name, :seo_title, :meta_description, :meta_keywords,
                   :facebook, :twitter, :instagram,
                   :customer_support_email

        attribute :logo_url do |store|
          image_url_for(store.logo)
        end

        # The setting alone, never Spree::Store#storefront_url, which falls
        # back to an allowed origin and then to the API's own address.
        attribute :storefront_url do |store|
          store.preferred_storefront_url.presence
        end

        attribute :company_registration, &:preferred_company_registration

        attribute :seller_pages, &:preferred_seller_pages

        # The public half of the store's signing key, which `@spree/mcp`
        # publishes in the store's profile. The first read creates the key, so
        # only the store endpoint renders it.
        typelize({ kty: :string, crv: :string, x: :string, y: :string, kid: :string, use: :string, alg: :string },
                 nullable: true, optional: true,
                 comment: "The public key agents check this store's signed requests with, as a JSON Web Key. " \
                          'Null when the store cannot sign. Only on GET /store.')
        attribute :signing_jwk, if: proc { params.key?(:server_side_key) }, &:published_signing_jwk

        # Describes the request's key, so only the store endpoint renders it,
        # never a webhook payload.
        attribute :server_side_key, if: proc { params.key?(:server_side_key) } do
          params[:server_side_key] == true
        end

        expandable_custom_fields
      end
    end
  end
end
