# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Admin
        # Serializes Spree::PromotionRule (and its STI subclasses) for the
        # admin promotion editor. Same shape as PromotionAction so the
        # frontend renders both with the same generic component.
        class PromotionRuleSerializer < BaseSerializer
          typelize type: [:string, comment: 'Rule type. Built-in: currency, country, channel, market, item_total, product, customer, ' \
                                            'customer_group, first_order, customer_logged_in, one_use_per_user, category, collection, ' \
                                            'tag, option_value. Extensions may register more.'],
                   promotion_id: :string,
                   preferences: 'Record<string, unknown>',
                   product_ids: [:string, multi: true, nullable: true],
                   category_ids: [:string, multi: true, nullable: true],
                   collection_ids: [:string, multi: true, nullable: true],
                   customer_ids: [:string, multi: true, nullable: true],
                   option_value_ids: [:string, multi: true, nullable: true]

          attributes created_at: :iso8601, updated_at: :iso8601

          attribute :type do |rule|
            rule.class.api_type
          end

          prefixed_id_attributes :promotion

          attribute :preferences, &:serialized_preferences

          # Association IDs for rules that wire products/taxons/users through
          # join tables. Returned as prefixed IDs to match the rest of the
          # API; null on rules that don't have the association. The matching
          # `products`/`categories`/`customers` collections below embed the
          # full records via their admin serializers so the SPA can render
          # names + extra info without an extra round-trip.
          attribute :product_ids do |rule|
            rule.products.map(&:prefixed_id) if rule.respond_to?(:products)
          end

          attribute :category_ids do |rule|
            rule.categories.map(&:prefixed_id) if rule.respond_to?(:categories)
          end

          attribute :collection_ids do |rule|
            rule.collections.map(&:prefixed_id) if rule.respond_to?(:collections)
          end

          attribute :customer_ids do |rule|
            rule.users.map(&:prefixed_id) if rule.respond_to?(:users)
          end

          attribute :option_value_ids do |rule|
            rule.option_values.map(&:prefixed_id) if rule.respond_to?(:option_values)
          end

          # Embed the related records so promotion-row summaries can render
          # names + extra info without a separate fetch. Rules that don't
          # carry a given collection (e.g. an ItemTotal rule has no
          # products) skip via `if:` and the key is omitted from the
          # payload.
          many :products,
               resource: proc { Spree.api.admin_product_serializer },
               if: proc { |rule| rule.respond_to?(:products) }

          many :categories,
               resource: proc { Spree.api.admin_category_serializer },
               if: proc { |rule| rule.respond_to?(:categories) }

          many :collections,
               resource: proc { Spree.api.admin_collection_serializer },
               if: proc { |rule| rule.respond_to?(:collections) }

          # Only for a caller who may read customers: a promotion is readable
          # under `read_promotions`, and a customer rule would otherwise carry
          # every targeted customer's email and notes along with it.
          many :customers,
               resource: proc { Spree.api.admin_customer_serializer },
               if: proc { |rule| rule.respond_to?(:customers) && params[:customer_records] }

          many :customer_groups,
               resource: proc { Spree.api.admin_customer_group_serializer },
               if: proc { |rule| rule.respond_to?(:customer_groups) }

          many :countries,
               resource: proc { Spree.api.admin_country_serializer },
               if: proc { |rule| rule.respond_to?(:countries) }

          many :channels,
               resource: Spree.api.admin_channel_serializer,
               if: proc { |rule| rule.respond_to?(:channels) }

          many :markets,
               resource: Spree.api.admin_market_serializer,
               if: proc { |rule| rule.respond_to?(:markets) }

          many :option_values,
               resource: proc { Spree.api.admin_option_value_serializer },
               if: proc { |rule| rule.respond_to?(:option_values) }
        end
      end
    end
  end
end
