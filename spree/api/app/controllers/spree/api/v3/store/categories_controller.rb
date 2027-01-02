module Spree
  module Api
    module V3
      module Store
        class CategoriesController < ResourceController
          include Spree::Api::V3::HttpCaching
          include Spree::Api::V3::Store::PermalinkLookup
          include Spree::Api::V3::Store::StorefrontVisibility

          resolves_buying_company!

          protected

          def model_class
            Spree::Category
          end

          def serializer_class
            Spree.api.category_serializer
          end

          # Exclude automatic (rule-based) rows still living in spree_categories
          # until the Phase 4 migration moves them to Collections (removed in 6.3).
          # A category not published on this channel is a 404, and so is its subtree.
          def scope
            super.manual.merge(storefront_categories)
          end

          # Tree order, as the merchant arranged it; a requested sort comes first.
          def apply_collection_sort(collection)
            collection.order(:lft)
          end

          # A category's position and its children's order change when a
          # sibling moves or is deleted, which its own timestamp misses.
          def cache_extra_fragments
            @cache_extra_fragments ||= model_class.where(store_id: current_store.id).
                                       pick(model_class.arel_table[:updated_at].maximum, Arel.star.count)
          end

          # `position` sorts through Spree::Category's sort scopes rather than
          # as an attribute, so it is listed here to stay in the contract.
          def additional_sort_fields
            %w[position]
          end

          def find_resource
            find_by_id_or_permalink!(scope, params[:id])
          end
        end
      end
    end
  end
end
