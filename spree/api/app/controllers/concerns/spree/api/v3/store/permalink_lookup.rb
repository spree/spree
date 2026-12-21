module Spree
  module Api
    module V3
      module Store
        # Finds a record with slug history (a product, category, collection or
        # policy) by prefixed id, or by its current slug or permalink or one it
        # used before a rename, in the request's locale and then the store's
        # default one. The response carries the current one, so a storefront
        # compares it and redirects.
        module PermalinkLookup
          extend ActiveSupport::Concern

          private

          def find_by_id_or_permalink!(records, id)
            slug_column = records.friendly_id_config.slug_column.to_sym

            records.find_by_prefix_id(id) ||
              find_with_fallback_default_locale { records.i18n.find_by!(slug_column => id) }
          rescue ActiveRecord::RecordNotFound
            find_with_fallback_default_locale { records.find_from_permalink_history!(id) }
          end
        end
      end
    end
  end
end
