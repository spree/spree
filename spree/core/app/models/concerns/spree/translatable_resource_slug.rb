module Spree
  module TranslatableResourceSlug
    extend ActiveSupport::Concern

    class_methods do
      # Finds the record that most recently used the permalink, through
      # FriendlyId's history, within the current scope. A renamed record keeps
      # resolving under its old URLs; the caller compares the record's current
      # permalink and redirects.
      #
      # @param permalink [String]
      # @return [ActiveRecord::Base]
      # @raise [ActiveRecord::RecordNotFound] when no record in scope used it
      def find_from_permalink_history!(permalink)
        from_permalink_history([permalink])[permalink] ||
          raise(ActiveRecord::RecordNotFound.new("Couldn't find #{name} with permalink=#{permalink}", name))
      end

      # Several permalinks at once, in two queries.
      #
      # @param permalinks [Array<String>]
      # @return [Hash{String => ActiveRecord::Base}] each permalink found, with
      #   the record in scope that most recently used it
      def from_permalink_history(permalinks)
        slugs = FriendlyId::Slug.where(sluggable_type: base_class.name, slug: permalinks)
        # friendly_id-mobility limits history to the current locale. An
        # untranslated slug is recorded under whichever locale was active when
        # it changed, so its history is read across all of them.
        slugs = slugs.unscope(where: :locale) unless translated_slug?
        history = slugs.order(created_at: :desc).pluck(:slug, :sluggable_id)
        records_by_id = where(id: history.map(&:last)).index_by(&:id)

        history.each_with_object({}) do |(slug, id), found|
          found[slug] ||= records_by_id[id]
        end.compact
      end

      private

      def translated_slug?
        respond_to?(:mobility_attributes) && mobility_attributes.include?(friendly_id_config.slug_column.to_s)
      end
    end

    included do
      def localized_slugs_for_store(store)
        supported_locales = store.supported_locales_list

        supported_locales.each_with_object({}) do |locale, hash|
          hash[locale] = I18n.with_locale(locale) { slug }
        end
      end
    end
  end
end
