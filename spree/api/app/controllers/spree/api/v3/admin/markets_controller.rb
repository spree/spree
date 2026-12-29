module Spree
  module Api
    module V3
      module Admin
        # Admin Markets surface. Markets are store-scoped (`store_id` column +
        # `acts_as_list scope: :store_id`), so the base ResourceController's
        # `scope` chain narrows appropriately when we restrict to
        # `current_store.markets`.
        #
        # `country_codes` and `supported_locales` are accepted as arrays on the
        # wire and translated by model setters (`Spree::Market#country_codes=`,
        # `#supported_locales=`).
        class MarketsController < ResourceController
          scoped_resource :settings

          request_params :market do |body|
            body.attribute :name, :string,
              required: true, on: :create,
              example: 'Europe',
              description: 'Display name, unique within the store.'
            body.attribute :currency, :currency,
              required: true, on: :create,
              example: 'EUR',
              description: 'ISO 4217 currency code.'
            body.attribute :default_locale, :locale,
              required: true, on: :create,
              example: 'de',
              description: 'Locale used as the market default. Always part of `supported_locales`.'
            body.attribute :tax_inclusive, :boolean,
              description: 'Whether the prices entered for this market include tax. True charges every customer the ' \
                           'price as entered, with their tax inside it; false adds tax at checkout.'
            body.attribute :tax_provider, :string,
              nullable: true,
              example: 'internal',
              description: 'Shorthand of the tax engine that prices this market, from the tax providers endpoint. Null uses the installation default.'
            body.attribute :business_entity_id, :id,
                           nullable: true,
                           description: 'The company that sells in this market, printed on its invoices. ' \
                                        "Null uses the store's default business entity."
            body.attribute :return_window_days, :integer,
                           nullable: true,
                           example: 30,
                           description: 'How many days after ordering a customer can open a return or an exchange, 30 unless set. ' \
                                        'Null means no limit. Staff can open one at any time.'
            body.attribute :withdrawal_period_days, :integer,
                           nullable: true,
                           example: 14,
                           description: 'How many days after delivery a customer can withdraw from the purchase, 14 unless set, ' \
                                        'the minimum in the EU. Null means the market grants no such right.'
            body.attribute :default, :boolean,
              description: 'Setting true demotes the previous default market of the store.'
            body.attribute :position, :integer, description: 'Sort order within the store; lower comes first.'
            body.attribute :supported_locales, :array, of: :locale,
              example: %w[de en],
              description: 'Locales available in this market. The default locale is always included.'
            body.attribute :country_codes, :array, of: :country,
              required: true, on: :create,
              example: %w[DE FR],
              description: 'ISO 3166-1 alpha-2 codes of the countries in this market. At least one is required.'
          end

          protected

          def model_class
            Spree::Market
          end

          def serializer_class
            Spree.api.admin_market_serializer
          end

          def collection_includes
            [:market_countries]
          end

          def scope
            super.ordered
          end
        end
      end
    end
  end
end
