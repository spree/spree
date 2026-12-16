module Spree
  module Api
    module V3
      module Seller
        # A seller the signed-in person may act for, as `/me` lists it.
        #
        # Carries what the panel's frame needs whatever the person's role: the
        # switcher's logo, where the seller stands with the marketplace, the
        # currencies prices are entered in and the timezone dates are read in. The profile holds the same values, but it
        # also exposes tax and billing details, so not every member may read it.
        class MembershipSerializer < V3::BaseSerializer
          typelize name: :string, slug: :string,
                   status: [:string, enum: Spree::Seller.statuses, enum_type_name: 'SellerStatus'],
                   sellable: :boolean, owner: :boolean,
                   logo_url: [:string, nullable: true],
                   square_logo_url: [:string, nullable: true],
                   default_currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                   supported_currencies: [:string, multi: true, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                   timezone: [:string, nullable: true, enum: Spree::TimeZones::SUGGESTED, enum_type_name: 'TimeZone']

          attributes :name, :slug, :status, :timezone

          attribute :sellable, &:sellable?

          # Whether the signed-in person is one of this seller's owners. Only an
          # owner may invite, or act on an owner or an owner's invitation.
          attribute :owner do |seller|
            params[:owned_seller_ids]&.include?(seller.id) || false
          end

          attribute :logo_url do |seller|
            image_url_for(seller.logo)
          end

          attribute :square_logo_url do |seller|
            image_url_for(seller.square_logo)
          end

          attribute :default_currency do |seller|
            seller.store&.default_currency
          end

          attribute :supported_currencies do |seller|
            seller.store&.supported_currencies_list&.map(&:iso_code) || []
          end
        end
      end
    end
  end
end
