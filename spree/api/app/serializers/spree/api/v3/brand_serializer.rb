module Spree
  module Api
    module V3
      # A brand as a shopper sees it: the name to show and the slug to route by.
      class BrandSerializer < BaseSerializer
        typelize name: :string, slug: :string

        attributes :name, :slug

        expandable_custom_fields
      end
    end
  end
end
