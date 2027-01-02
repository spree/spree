# frozen_string_literal: true

require 'sqids'

module Spree
  # Adds Stripe-style prefixed IDs to Spree models using Sqids encoding.
  # IDs are computed on the fly from integer primary keys -- no database column needed.
  #
  # e.g., Product with id=12345 -> "prod_86Rf07xd4z"
  #
  #   class Product < Spree.base_class
  #     has_prefix_id :prod
  #   end
  module PrefixedId
    extend ActiveSupport::Concern

    SQIDS = Sqids.new(min_length: 10)

    # A prefixed ID is read up to its first underscore, and `prefixed_id?`
    # does not recognise a digit before it.
    PREFIX_FORMAT = /\A[a-z]+\z/

    included do
      class_attribute :_prefix_id_prefix, instance_writer: false
    end

    # Automatically resolve prefixed ID strings for belongs_to foreign keys.
    # e.g., product.assign_attributes(tax_category_id: "tc_86Rf07xd4z") will
    # decode the prefixed ID to the integer primary key.
    def assign_attributes(new_attributes)
      return super if new_attributes.blank?

      attrs = new_attributes.to_h
      needs_resolution = attrs.any? do |key, value|
        key_s = key.to_s
        (value.is_a?(String) && key_s.end_with?('_id') && Spree::PrefixedId.prefixed_id?(value)) ||
          (value.is_a?(Array) && key_s.end_with?('_ids') && value.any? { |v| Spree::PrefixedId.prefixed_id?(v) })
      end

      return super unless needs_resolution

      resolved = attrs.each_with_object({}.with_indifferent_access) do |(key, value), hash|
        key_s = key.to_s
        if value.is_a?(String) && key_s.end_with?('_id') && Spree::PrefixedId.prefixed_id?(value)
          hash[key] = self.class.resolve_prefixed_id_for_attribute(key_s, value)
        elsif value.is_a?(Array) && key_s.end_with?('_ids')
          hash[key] = self.class.resolve_prefixed_ids_for_attribute(key_s, value)
        else
          hash[key] = value
        end
      end

      super(resolved)
    end

    # Returns the Stripe-style prefixed ID, or nil for unsaved records and
    # models without `has_prefix_id`.
    def prefixed_id
      self.class.prefixed_id_for(id)
    end

    # Use prefixed_id for URL params when available.
    # Skip if FriendlyId is used (it has its own to_param using slug).
    def to_param
      return super if self.class.respond_to?(:friendly_id_config)
      return super unless self.class._prefix_id_prefix.present?

      prefixed_id.presence || super
    end

    # Module-level methods for use without a model context (e.g., from ParamsNormalizer)
    def self.prefixed_id?(value)
      value.is_a?(String) && value.match?(/\A[a-z]+_[a-zA-Z0-9]+\z/)
    end

    def self.decode_prefixed_id(prefixed_id_string)
      return nil if prefixed_id_string.blank?

      parts = prefixed_id_string.to_s.split('_', 2)
      return nil if parts.length != 2

      _prefix, encoded = parts
      id = SQIDS.decode(encoded).first
      # Sqids decodes any string, and a long enough one decodes to a number
      # past what it can encode or a database id can hold, which then breaks
      # whatever compares, re-encodes or queries it. No record has that id.
      id if id && id <= Sqids.max_value
    end

    class_methods do
      def has_prefix_id(prefix)
        prefix = prefix.to_s
        unless prefix.match?(Spree::PrefixedId::PREFIX_FORMAT)
          raise ArgumentError, "#{name}: prefixed ID prefix #{prefix.inspect} must be lowercase letters only (e.g. :sizeguide, not :size_guide)"
        end

        self._prefix_id_prefix = prefix
      end

      def prefixed_id?(value)
        Spree::PrefixedId.prefixed_id?(value)
      end

      # Memoized map of foreign_key → belongs_to reflection for prefixed ID resolution.
      def belongs_to_reflections_by_fk
        @belongs_to_reflections_by_fk ||= reflect_on_all_associations(:belongs_to)
          .reject(&:polymorphic?)
          .index_by { |a| a.foreign_key.to_s }
      end

      # Resolve a prefixed ID string for a belongs_to foreign key attribute.
      # Uses the association's target class to validate the record exists.
      # Only resolves when a matching belongs_to association exists — columns
      # like external_id that happen to end with _id are left untouched.
      # Resolves aliased FKs (via alias_attribute) to their canonical name.
      def resolve_prefixed_id_for_attribute(attribute_name, prefixed_id_value)
        canonical_name = attribute_aliases[attribute_name] || attribute_name
        reflection = belongs_to_reflections_by_fk[canonical_name]

        if reflection
          reflection.klass.find_by_param!(prefixed_id_value).id
        else
          prefixed_id_value
        end
      end

      # Resolve an array of prefixed IDs for a has_many _ids setter.
      # Infers the target class from the association name (e.g., taxon_ids → taxons → Spree::Category).
      # Only resolves when a matching association exists.
      def resolve_prefixed_ids_for_attribute(attribute_name, values)
        association_name = attribute_name.sub(/_ids$/, '').pluralize
        reflection = reflect_on_association(association_name.to_sym)
        klass = reflection&.klass

        return values unless klass

        # A model with a lookup of its own (Order) resolves each id through it.
        unless klass.method(:find_by_param).owner == Spree::PrefixedId::ClassMethods
          return values.map { |v| Spree::PrefixedId.prefixed_id?(v) ? klass.find_by_param!(v).id : v }
        end

        # One lookup for the whole list rather than one per id.
        decoded = values.select { |v| Spree::PrefixedId.prefixed_id?(v) }.index_with { |v| klass.decode_own_prefixed_id(v) }
        existing_ids = decoded.empty? ? [] : klass.where(id: decoded.values.compact).pluck(:id)

        values.map do |v|
          next v unless decoded.key?(v)

          id = decoded[v]
          raise ActiveRecord::RecordNotFound.new("Couldn't find #{klass.name} with param=#{v}", klass.name) unless id && existing_ids.include?(id)

          id
        end
      end

      # Builds the prefixed id for a raw primary key without loading the row —
      # for serializing foreign keys (e.g. Order#cart_id) where fetching the
      # associated record just to re-encode its id would be wasted I/O.
      #
      # Answers nil when the model has no prefix, so no client ever sees a
      # bare `_<sqid>`, and for a key Sqids cannot encode (not an integer,
      # negative, or past its range).
      # @param id [Integer, String, nil]
      # @return [String, nil]
      def prefixed_id_for(id)
        return nil if _prefix_id_prefix.blank?

        key = id.is_a?(Integer) ? id : Integer(id.to_s, 10, exception: false)
        "#{_prefix_id_prefix}_#{Spree::PrefixedId::SQIDS.encode([key])}" if key
      rescue ArgumentError
        nil
      end

      # The lookups below record the value as the caller sent it on the error,
      # so the API can tell a caller who sent a database number what to send.
      def find_by_prefix_id!(prefixed_id)
        decoded = decode_own_prefixed_id(prefixed_id)
        raise ActiveRecord::RecordNotFound.new("Couldn't find #{name} with prefixed id=#{prefixed_id}", name, nil, prefixed_id.to_s) unless decoded

        find(decoded)
      end

      def find_by_prefix_id(prefixed_id)
        decoded = decode_own_prefixed_id(prefixed_id)
        return nil unless decoded

        find_by(id: decoded)
      end

      # Rejects prefixed IDs from other models — an or_ ID must never
      # resolve a cart just because the numeric payloads collide.
      def decode_own_prefixed_id(prefixed_id)
        if _prefix_id_prefix.present?
          expected = "#{_prefix_id_prefix}_"
          return nil unless prefixed_id.to_s.start_with?(expected)
        end

        Spree::PrefixedId.decode_prefixed_id(prefixed_id)
      end

      # Model-scoped decode: answers nil for another model's prefixed ID, like
      # +find_by_prefix_id+. Use +Spree::PrefixedId.decode_prefixed_id+ when
      # any model's ID is acceptable.
      def decode_prefixed_id(prefixed_id_string)
        decode_own_prefixed_id(prefixed_id_string)
      end

      # Find by prefixed ID first, falling back to integer id for backwards compatibility.
      def find_by_param(param)
        return nil if param.blank?

        find_by_prefix_id(param) || (find_by(id: param) if param.to_s.match?(/\A\d+\z/))
      end

      def find_by_param!(param)
        find_by_param(param) || raise(ActiveRecord::RecordNotFound.new("Couldn't find #{name} with param=#{param}", name, nil, param.to_s))
      end
    end
  end
end
