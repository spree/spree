module Spree
  # Finds or adds the option types and values a write names, under the rule
  # the store sets for sellers (`seller_option_additions`). Product saves, the
  # product CSV import and the option endpoints all go through it, so a seller
  # meets one rule wherever they write. Staff pass no seller and are not
  # restricted (docs/plans/6.2-seller-permissions.md).
  #
  # Sellers only add. An option that exists is returned as it is, never
  # changed. What a seller adds records the seller and, for a type, starts
  # out of the storefront filters until staff switch it on.
  class OptionAdditions
    # The most new options one seller write may add, so a wrongly mapped
    # field cannot fill the shared list.
    MAX_ADDED = 100

    attr_reader :store, :seller

    # @param store [Spree::Store]
    # The `[name, value]` pairs a product payload's variants name.
    #
    # @param variants [Array<Hash, ActionController::Parameters>, nil]
    # @return [Array<Array(String, String)>]
    def self.option_pairs(variants)
      Array(variants).flat_map { |variant| Array(variant.to_h.with_indifferent_access[:options]) }.
        map { |option| option.to_h.with_indifferent_access }.
        select { |option| option[:name].present? && option[:value].present? }.
        map { |option| [option[:name], option[:value]] }
    end

    # Words refusals as a product's errors on `variants`, the shape a
    # product save answers with.
    #
    # @param errors [ActiveModel::Errors]
    # @param refusals [Array<Hash>] from {#refusals}
    def self.add_refusal_errors(errors, refusals)
      refusals.each do |refusal|
        errors.add(:variants, refusal[:code], message: I18n.t("spree.errors.messages.#{refusal[:code]}", **refusal[:options]))
      end
    end

    # @param seller [Spree::Seller, nil] who is writing; nil for staff
    # @param level [String, nil] overrides what the writer may add
    def initialize(store:, seller: nil, level: nil)
      @store = store
      @seller = seller
      @level = level
    end

    # What this writer may add: `none`, `values` or `types_and_values`. Only
    # an approved seller adds, because what they add is visible to every
    # seller at once.
    #
    # @return [String]
    def level
      return @level if @level
      return 'types_and_values' if seller.nil?
      # A deleted seller stays approved, and its queued imports still run.
      return 'none' unless seller.approved? && !seller.deleted?

      store.preferred_seller_option_additions
    end

    def types_allowed?
      level == 'types_and_values'
    end

    def values_allowed?
      %w[values types_and_values].include?(level)
    end

    # The options the pairs name that the store lacks.
    #
    # @param pairs [Array<Array(String, String)>] option type names and value names
    # @return [Array<Hash>] `{ name:, value:, option_type: }`, the type nil when it is missing too
    def unknown(pairs)
      Spree::OptionType.unknown_options(store, pairs)
    end

    # Why the options named cannot be used, without writing anything.
    #
    # @param unknown [Array<Hash>] from {#unknown}, when the caller has it
    # @return [Array<Hash>] one `{ code:, options: }` per refused option, for
    #   the caller to word under `spree.errors.messages` or its own scope
    def refusals(pairs, unknown: self.unknown(pairs))
      unknown.filter_map do |option|
        if option[:option_type].nil?
          next refusal(:unknown_option_type, name: option[:name]) unless types_allowed?

          name_refusal(Spree::OptionType, option[:name]) || name_refusal(Spree::OptionValue, option[:value])
        else
          next refusal(:unknown_option_value, value: option[:value], option_type: option[:option_type].label) unless values_allowed?

          name_refusal(Spree::OptionValue, option[:value])
        end
      end
    end

    # Adds the types and values the pairs name that the store lacks. Check
    # {#refusals} first. Created in sorted order so two writes cannot deadlock.
    #
    # @param unknown [Array<Hash>] from {#unknown}, when the caller has it
    # @return [Array<Spree::OptionValue>] the values added
    def add!(pairs, unknown: self.unknown(pairs))
      types = {}
      unknown.sort_by { |option| [option[:name].parameterize, option[:value].parameterize] }.map do |option|
        type = option[:option_type] || (types[option[:name].parameterize] ||= add_option_type(label: option[:name]).first)
        add_option_value(type, label: option[:value]).first
      end
    end

    # @return [Array(Spree::OptionType, Boolean)] the type, and whether it is new
    # @raise [ActiveRecord::RecordInvalid] when the type cannot be saved, or
    #   is new and the writer may not add one
    def add_option_type(label:, name: nil, kind: nil)
      find_or_create(Spree::OptionType.for_store(store), name.presence || label) do
        refuse!(Spree::OptionType, 'spree.seller_option_types_managed') unless types_allowed?
        attributes = { store: store, label: label, name: name.presence, kind: kind.presence || 'dropdown', created_by: creator }
        attributes[:filterable] = false if seller
        Spree::OptionType.new(attributes)
      end
    end

    # @return [Array(Spree::OptionValue, Boolean)] the value, and whether it is new
    # @raise [ActiveRecord::RecordInvalid] when the value cannot be saved, or
    #   is new and the writer may not add one
    def add_option_value(option_type, label:, name: nil, color_code: nil)
      find_or_create(Spree::OptionValue.where(option_type: option_type), name.presence || label) do
        refuse!(Spree::OptionValue, 'spree.seller_option_values_managed') unless values_allowed?
        Spree::OptionValue.new(option_type: option_type, label: label, name: name.presence, color_code: color_code.presence,
                               created_by: creator)
      end
    end

    private

    # The seller, or for staff whoever made the request.
    def creator
      seller || Spree::Current.actor
    end

    def refusal(code, **)
      { code: code, options: { ** } }
    end

    def refuse!(model, message_key)
      record = model.new
      record.errors.add(:base, I18n.t(message_key))
      raise ActiveRecord::RecordInvalid, record
    end

    # A name that cannot be stored: one with no Latin letters or digits
    # comes out of `parameterize` blank, and a long one exceeds the column.
    def name_refusal(model, label)
      return refusal(:option_name_required, label: label) if label.to_s.parameterize.blank?
      return if label.to_s.squish.length <= model::MAX_NAME_LENGTH

      refusal(:option_name_too_long, label: label.to_s.truncate(40), count: model::MAX_NAME_LENGTH)
    end

    # A savepoint, so a name another write has just taken is re-read rather
    # than aborting the caller's transaction (PostgreSQL refuses every
    # statement after a failed one). The model's own "taken" error is the
    # same race seen earlier. Nothing is touched: a new option changes nothing
    # about the products that use its type.
    def find_or_create(scope, name)
      existing = scope.with_name(name).first
      return [existing, false] if existing

      record = yield
      validate!(record)
      ActiveRecord::Base.no_touching do
        record.class.transaction(requires_new: true) { record.save! }
      end
      [record, true]
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      raise unless e.is_a?(ActiveRecord::RecordNotUnique) || e.record.errors.of_kind?(:name, :taken)

      # A locking read sees the other write's committed row; a plain one
      # inside MySQL's repeatable-read snapshot would not.
      [scope.with_name(name).lock.first!, false]
    end

    def validate!(record)
      return if record.valid?

      if record.name.blank? && record.label.present?
        record.errors.delete(:name)
        record.errors.add(:name, :latin_letters_required, message: I18n.t('spree.errors.messages.option_latin_name_required', label: record.label))
      end
      raise ActiveRecord::RecordInvalid, record
    end
  end
end
