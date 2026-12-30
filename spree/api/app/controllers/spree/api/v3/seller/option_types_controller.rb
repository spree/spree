module Spree
  module Api
    module V3
      module Seller
        # The marketplace's option types (Size, Colour) and their values, for
        # the variants builder on a seller's product form.
        #
        # A seller adds a type only when the store's `seller_option_additions`
        # is `types_and_values`, and never changes one: there is no update or
        # delete here, and `write_products` grants `manage` on option types in
        # the ability, so the missing endpoints are what protect the shared
        # list (docs/plans/6.2-seller-permissions.md).
        #
        # Gated on the `products` scope, as delivery profiles are, rather than a
        # key of its own: option types and values are resources of the
        # `products` scope on both branches (the operator's endpoint uses it
        # too), and this list exists only for the product form.
        #
        # Option types belong to the store rather than to a seller, so this is
        # not rooted in `current_seller` — the store comes from the seller,
        # which is what keeps it scoped.
        class OptionTypesController < Seller::ResourceController
          include Spree::Api::V3::OptionAdditionsResource

          scoped_resource :products

          request_params :option_type do |body|
            body.attribute :label, :string, required: true, on: :create, example: 'Material'
            body.attribute :name, :string,
                           example: 'material',
                           description: 'Made from the label when left out. Needed when the label has no Latin letters.'
            body.attribute :kind, :string, choices: Spree::OptionType::KINDS
          end

          protected

          def model_class
            Spree::OptionType
          end

          def serializer_class
            Spree.api.seller_option_type_serializer
          end

          def scope
            model_class.for_store(current_store).preload_associations_lazily.i18n
          end

          def option_additions_seller
            current_seller
          end

          # A type the seller adds starts out of the storefront filters. The
          # service refuses it when the store's setting does not allow it.
          def add_option
            option_additions.add_option_type(**addition_params.slice(:label, :name, :kind))
          end
        end
      end
    end
  end
end
