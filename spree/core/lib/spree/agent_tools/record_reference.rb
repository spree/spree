module Spree
  module AgentTools
    # Resolves what a merchant calls a record — an order's number, a
    # product's slug, a customer's email — to its prefixed id.
    #
    # The Admin API addresses records only by prefixed id, so a model handed
    # "the timeline for R123456789" either searched first or, more often,
    # sent the number and reported the endpoint's "not found" as a fact.
    #
    # The lookup follows the Store API's: a translated slug is matched in
    # each of the store's locales, and a slug the record has since replaced
    # through its history. It runs through the resource's own store scope and
    # the caller's ability, as the endpoint the call goes to would.
    module RecordReference
      class << self
        # @param entry [Spree::AgentTools::ResourceMap::Entry] the resource `value` names
        # @param value [String, nil]
        # @param context [Spree::AgentTools::Context]
        # @return [String, nil] the record's prefixed id, or nil when nothing matched
        def resolve(entry, value, context)
          return if value.blank? || !entry.readable_by?(context)

          column = column_for(entry.model_class)
          return if column.nil?

          scope = entry.scope_for(context)
          value = value.to_s.strip
          # A slug can look like an id (`sel_studio`), so a value of that shape
          # is taken as one only when it is one, as the Store API does.
          return value if Spree::PrefixedId.prefixed_id?(value) && scope.find_by_prefix_id(value)

          find(scope, column, value, context.store)&.prefixed_id
        rescue ActiveRecord::RecordNotFound, ResourceMap::UnscopedResourceError
          nil
        end

        # The column a record is named by in place of its id: one a model
        # declares as its `reference_column`, a friendly_id model's slug, or
        # the number of a numbered record. Nil for a record with none.
        #
        # @param model [Class]
        # @return [String, nil]
        def column_for(model)
          declared = model.try(:reference_column)
          return declared.to_s if declared

          return model.friendly_id_config.slug_column.to_s if model.respond_to?(:friendly_id_config)

          'number' if model.include?(Spree::NumberIdentifier)
        end

        private

        # Numbers are stored upper case and slugs lower case, so the value is
        # tried as given and in both cases: one indexed lookup. Only a column
        # the model holds unique whatever its case, such as a customer's
        # email, goes on to a LOWER() match, which cannot use the index.
        def find(scope, column, value, store)
          candidates = [value, value.downcase, value.upcase].uniq
          record = translated?(scope.klass, column) ? find_translated(scope, column, candidates, store) : scope.find_by(column => candidates)
          record ||= scope.find_by(scope.klass.arel_table[column].lower.eq(value.downcase)) if case_insensitive?(scope.klass, column)

          record || from_history(scope, value, store)
        end

        def case_insensitive?(model, column)
          model.validators_on(column.to_sym).any? do |validator|
            validator.kind == :uniqueness && validator.options[:case_sensitive] == false
          end
        end

        def translated?(model, column)
          model.respond_to?(:mobility_attributes) && model.mobility_attributes.include?(column)
        end

        # The current locale and the store's default first, as the Store API
        # tries them, then the store's other locales: a merchant may paste
        # the storefront link of any of them.
        def find_translated(scope, column, candidates, store)
          lookup_locales(store).lazy.filter_map do |locale|
            Mobility.with_locale(locale) { scope.i18n.find_by(column => candidates) }
          end.first
        end

        def lookup_locales(store)
          [Mobility.locale, store&.default_market&.default_locale, *store&.supported_locales_list].compact.map(&:to_s).uniq
        end

        # A slug the record has since replaced. friendly_id's own finder
        # covers a model without the translated history lookup, but reads a
        # value of digits alone as a database id, which is never a name.
        def from_history(scope, value, store)
          if scope.respond_to?(:find_from_permalink_history!)
            return lookup_locales(store).lazy.filter_map do |locale|
              Mobility.with_locale(locale) { scope.find_from_permalink_history!(value) }
            rescue ActiveRecord::RecordNotFound
              nil
            end.first
          end

          model = scope.klass
          return unless model.respond_to?(:friendly_id_config) && model.friendly_id_config.uses?(:history)
          return if value.match?(/\A\d+\z/)

          scope.friendly.find(value)
        end
      end
    end
  end
end
