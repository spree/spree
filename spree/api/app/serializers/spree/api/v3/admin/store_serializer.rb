module Spree
  module Api
    module V3
      module Admin
        class StoreSerializer < V3::StoreSerializer
          typelize url: :string, code: :string, api_url: :string,
                   default_currency: [:string, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'], default_locale: [:string, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   default_country_code: [:string, nullable: true, enum: Spree::IsoData.country_codes, enum_type_name: 'CountryCode'],
                   supported_currencies: [:string, multi: true, enum: Spree::Money::Rounding::CURRENCY_CODES, enum_type_name: 'CurrencyCode'],
                   supported_locales: [:string, multi: true, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   available_locales: [:string, multi: true, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   mailer_logo_url: [:string, nullable: true],
                   mail_from_address: [:string, nullable: true],
                   new_order_notifications_email: [:string, nullable: true],
                   order_routing_strategy: [:string, comment: 'Order routing strategy. Built-in: rules. Extensions may register more.'],
                   payout_provider: [:string, nullable: true, comment: 'Payout provider; null uses the installation default. Built-in: system. Provider gems register more (e.g. stripe).'],
                   order_number_sequence_started: :boolean,
                   agentic_channel_id: [:string, nullable: true],
                   metadata: 'Record<string, unknown>'

          attributes :metadata,
                     :code,
                     :default_currency,
                     :default_locale,
                     :default_country_code,
                     :mail_from_address,
                     :new_order_notifications_email,
                     created_at: :iso8601, updated_at: :iso8601

          api_type_attributes :order_routing_strategy, :payout_provider

          # The first two read through `api_type_attributes` above; the money
          # and rate settings are formatted below.
          preference_attributes Spree::Store, except: %i[order_routing_strategy payout_provider
                                                         default_minimum_payout_amount default_commission_tax_rate]
          typelize weight_unit: [:string, enum: Spree::Variant::WEIGHT_UNITS, enum_type_name: 'WeightUnit']

          # Once the counter has issued a number the starting value no longer
          # applies, so the settings page can say that instead of accepting a
          # value that does nothing.
          attribute :order_number_sequence_started do |store|
            Spree::NumberSequence.started?(store: store)
          end

          typelize default_minimum_payout_amount: [:string, nullable: true]

          attribute :default_minimum_payout_amount do |store|
            Spree::Money::Rounding.format(store.preferred_default_minimum_payout_amount, store.default_currency, unit_price: true)
          end

          rate_attributes :default_commission_tax_rate

          attribute :url, &:storefront_url

          # The backend's own public URL — what a headless client sets as its
          # Store API endpoint (distinct from `url`, the storefront's URL).
          attribute :api_url, &:formatted_url

          # The Getting Started checklist in display order. Task names map to
          # frontend copy/components by convention.
          many :setup_tasks,
               resource: proc { Spree.api.admin_setup_task_serializer }

          attribute :supported_currencies do |store|
            store.supported_currencies_list.map(&:iso_code)
          end

          attribute :supported_locales, &:supported_locales_list

          # Canonical set of locales a merchant may translate content into,
          # independent of the store's currently-configured locales. Identical
          # for every store, so the locale pickers can offer the full list
          # rather than only locales already in use (avoids a chicken-and-egg
          # where a new locale can never be added). See `Spree::Locales::ALL`.
          attribute :available_locales do
            Spree::Locales::ALL
          end

          attribute :mailer_logo_url do |store|
            image_url_for(store.mailer_logo)
          end

          # The channel orders from shoppers' AI agents land in.
          prefixed_id_attributes :agentic_channel
          one :agentic_channel, resource: proc { Spree.api.admin_channel_serializer }, if: proc { expand?('agentic_channel') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
