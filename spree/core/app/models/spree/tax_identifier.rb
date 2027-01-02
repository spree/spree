module Spree
  # The buyer's tax registration — a VAT or business number, typed by kind.
  # Handed to a tax provider through {Spree::TaxProvider::Base#estimate}, where
  # it is what makes EU B2B reverse charge possible.
  #
  # Owners, exactly one per row: a customer (the durable profile value), a
  # company (the business a customer buys for), a cart (an override entered
  # during checkout) or an order (the frozen snapshot taken at completion).
  # Orders keep a copy rather than a reference because a registration can be
  # changed or withdrawn later, and an invoice must still show what was true
  # when it was issued.
  #
  # A **seller** owns one too, and it faces the other way: the others say how
  # the buyer is taxed, while a seller's registration is what the marketplace's
  # own commission invoice is made out to, and what makes EU reverse charge on
  # that fee possible (docs/plans/6.0-multi-vendor-marketplace.md Decision 12).
  #
  # == The +kind+ column
  #
  # Which registration this is — an EU VAT number, a UK one, an Australian
  # business number. Any string is accepted, and nothing here narrows it: the
  # kinds that exist are the ones somebody has a validator or a provider for,
  # and core ships one, the format check for +eu_vat+.
  #
  # It does have to match the key that validator is registered under in
  # {Spree.tax_identifier_validators}, because that lookup is by exact string. A kind
  # nothing is registered for is stored and used as entered — never
  # format-checked, never sent to a registry — and {#validatable?} reports as
  # much. So a misspelled kind fails silently rather than loudly, and a VAT
  # number filed under +vat+ rather than +eu_vat+ skips the check core does
  # ship.
  #
  # The kinds in circulation read as a region or country prefix plus the tax's
  # name: +eu_vat+, +gb_vat+, +ch_vat+, +au_abn+. Matching that spares a
  # validator gem and a storefront from having to agree with each other
  # directly. It is a habit of the gems that use it, not a rule this model
  # applies.
  class TaxIdentifier < Spree.base_class
    publishes_event :number_changed

    has_prefix_id :txi

    # The registrations Spree has names for, offered wherever somebody picks one.
    KINDS = %w[eu_vat gb_vat ch_vat au_abn us_ein].freeze

    # Statuses the platform records rather than the buyer chooses: nil means
    # validation was never attempted, which includes having no validator
    # registered for the kind.
    VALIDATION_STATUSES = %w[pending verified unverified unavailable unsupported].freeze

    # What a payment session keeps of the number its amount was taxed with.
    SNAPSHOT_ATTRIBUTES = %w[id kind value validation_status validated_at validation_evidence].freeze

    # Which link of the resolution chain produced an order's snapshot.
    SOURCES = %w[override company customer].freeze

    # Owners that may hold several numbers of one kind, one per country: a
    # company the store sells as is often registered for VAT wherever it
    # keeps stock (docs/plans/6.1-invoices-and-receipts.md, Decision 20).
    # A buyer's number decides tax, so buyers keep one per kind. The unique
    # index that backs one per kind leaves these owners out by name, so a new
    # entry here needs a migration.
    PER_COUNTRY_OWNER_TYPES = %w[Spree::BusinessEntity].freeze

    # Whoever holds this registration. Polymorphic rather than one nullable FK
    # per owner: there is one relationship here with two cardinalities — a
    # customer, company or seller holds one per kind, a cart or order holds
    # one — and a further owner should cost no schema change. A business
    # entity holds one per kind and country.
    belongs_to :owner, polymorphic: true

    # Whitespace and case only. Punctuation is deliberately kept: for several
    # kinds it is part of the canonical number (Switzerland's CHE-123.456.789
    # MWST, Canada's PST-1234-5678), and the buyer's own spelling is what they
    # will recognise on an invoice. A validator needing a different wire format
    # produces it itself.
    normalizes :value, with: ->(value) { value&.to_s&.gsub(/\s+/, '')&.upcase }

    # A verdict belongs to the number it answered about, so changing the number
    # ends it. Reset as part of the write, not afterwards: the response to the
    # request that made the change has to report the new state, not a stale
    # verdict or a blank one.
    before_save :mark_number_changed, if: :number_changing?
    after_commit :publish_number_changed, on: %i[create update]

    validates :kind, :value, presence: true
    # One per kind per owner — what the storefront upsert assumes, and what
    # makes resolution deterministic. A business entity may hold one per
    # country of a kind whose numbers name their country.
    validates :kind, uniqueness: { scope: [:owner_type, :owner_id] }, unless: :per_country_owner?
    validate :one_per_kind_and_country, if: :per_country_owner?
    # Data hygiene, not a format claim — no tax regime issues numbers this long.
    validates :value, length: { maximum: 64 }
    validates :validation_status, inclusion: { in: VALIDATION_STATUSES }, allow_nil: true
    validates :source, inclusion: { in: SOURCES }, allow_nil: true
    # An order's snapshot is a copy of a number already accepted, so a rule
    # tightened since — or a country leaving the VAT area — must not fail the
    # order it was placed on.
    validate :value_format, unless: :order_owned?
    # Registrations exist only on legal-entity nodes — a division's purchases
    # read theirs through the legal entity. A validation rather than a schema
    # difference, so a per-division foreign registration can be allowed later
    # by relaxing this alone.
    validate :company_is_legal_entity

    # Set by the storefront's write path on a company's number.
    attr_accessor :changed_by_customer

    scope :for_kind, ->(kind) { where(kind: kind) }
    scope :verified, -> { where(validation_status: 'verified') }

    # Every kind a form can offer: the ones Spree names, then those an extension
    # registered a validator for.
    #
    # @return [Array<Spree::TaxIdentifierKind>]
    def self.available_kinds
      (KINDS | Spree.tax_identifier_validators.keys.map(&:to_s)).map { |kind| Spree::TaxIdentifierKind.new(kind: kind) }
    end

    # What a sale is taxed with, as plain values, naming whose number it was.
    #
    # @return [Hash]
    def to_snapshot
      whose = { 'Spree::Cart' => 'override', 'Spree::Company' => 'company' }.fetch(owner_type, 'customer')

      slice(*SNAPSHOT_ATTRIBUTES).merge('source' => source || whose).as_json
    end

    # @param snapshot [Hash]
    # @return [Spree::TaxIdentifier, nil] an unsaved copy under the original's id, nil for a sale that had no number
    def self.from_snapshot(snapshot)
      new(snapshot.slice(*SNAPSHOT_ATTRIBUTES, 'source')) if snapshot['value'].present?
    end

    # An order-owned row is a completion snapshot: immutable once written, so
    # the tax treatment of a placed order can always be explained.
    def readonly?
      persisted? && order_owned?
    end

    def verified?
      validation_status == 'verified'
    end

    # The country that issued the number, when its kind's validator can read
    # one from it: +GR+ for a Greek +EL+ number, +GB+ for Northern Ireland's
    # +XI+.
    #
    # @return [String, nil] ISO 3166-1 alpha-2
    def country_code
      validator = validator_class
      validator.country_code(value) if value.present? && validator.respond_to?(:country_code)
    end

    # Whether a registry can be asked about a number of this kind here. What
    # tells the admin apart the two reasons a row has no verdict: not attempted
    # yet, or nothing here knows how to ask.
    #
    # A format-only validator does not count. Core registers one for +eu_vat+,
    # so a stock install rejects a mistyped VAT number on save and still leaves
    # the verdict blank — the shape being right is not evidence that the
    # business is registered, and only a registry can supply that.
    #
    # @return [Boolean]
    def validatable?
      return false if order_owned?

      validator = validator_class
      return false if validator.nil?
      # A validator predating the predicate, or one not built on Base at all —
      # the registry takes any class name. Assume it can ask, which is what
      # every validator did before the predicate existed.
      return true unless validator.respond_to?(:checks_registry?)

      validator.checks_registry?
    end

    private

    # An order-owned row is the frozen completion snapshot, which is what makes
    # it immutable and exempt from re-validation.
    def order_owned?
      owner_type == 'Spree::Order'
    end

    def per_country_owner?
      PER_COUNTRY_OWNER_TYPES.include?(owner_type)
    end

    # Read from the owner's own list rather than the database: its numbers are
    # saved together, so two new ones for one country have to see each other.
    # Of two being saved, the later takes the error. A saved number that is
    # not changing is never validated, so it refuses a rival wherever it sits
    # in the list.
    def one_per_kind_and_country
      return if owner.nil?

      listed = owner.tax_identifiers.reject(&:marked_for_destruction?)
      position = listed.index(self) || listed.size
      taken = listed.each_with_index.any? do |other, index|
        next false if other == self || other.kind != kind || other.country_code != country_code

        index < position || !other.changed_for_autosave?
      end
      return unless taken
      return errors.add(:value, :kind_taken, kind: kind_label) if country_code.nil?

      country = Spree::Country.by_iso(country_code)&.name || country_code
      errors.add(:value, :country_taken, kind: kind_label, country: country)
    end

    # Format knowledge lives entirely in the registered validator, so a kind
    # with none is accepted as entered: a single rule spanning every tax regime
    # on earth would be a guess, and its failure mode is turning away a real
    # business customer.
    def value_format
      # Blank is the presence validation's business; saying it twice for one
      # mistake helps nobody.
      return if value.blank?

      validator = validator_class
      return if validator.nil?
      return if validator.valid_format?(value)

      # Named after the regime the buyer picked rather than left generic: "is
      # invalid" on a field labelled Number tells them nothing they can act on,
      # and the same validation speaks for every kind an extension registers.
      errors.add(:value, :invalid, kind: kind_label)
    end

    # The kind as the dashboard shows it, falling back to the raw key so an
    # extension's kind reads as itself rather than blank.
    def kind_label
      Spree::TaxIdentifierKind.new(kind: kind).name
    end

    # The class registered for this kind, or nil when nothing is registered and
    # when what is registered cannot be loaded.
    #
    # A registry entry naming a class that is gone — an initializer left behind
    # after its gem was dropped, or a typo — used to be inert, since the lookup
    # only asked whether the key existed. It is read on every save and on every
    # admin serialization, so letting it raise would take out the whole tax
    # identifier listing over one stale line of configuration.
    # Deliberately not memoized: the registry is mutable configuration, and a
    # cached class would go on answering for a validator that has since been
    # swapped. The lookup costs microseconds against a request that also hits
    # the database.
    def validator_class
      Spree.tax_identifier_validators[kind].presence&.to_s&.safe_constantize
    end

    def number_changing?
      !order_owned? && (will_save_change_to_value? || will_save_change_to_kind?)
    end

    def mark_number_changed
      self.customer_changed_at = changed_by_customer ? Time.current : nil
      reset_validation_verdict
    end

    # `pending` when something here can answer for the new number, and nothing at
    # all when nothing can — a kind with no validator gets no promise, and the old
    # answer cannot stay: Purchase::Taxation#best_of prefers a verified row, so a
    # stale `verified` would be actively chosen to decide tax.
    #
    # A new row has no earlier verdict to invalidate, so a number imported with one
    # already recorded keeps it.
    def reset_validation_verdict
      return if new_record? && !validatable?

      self.validation_status = validatable? ? 'pending' : nil
      self.validated_at = nil
      self.validation_evidence = nil unless validatable?
    end

    # Announces the fact; Spree::TaxIdentifierValidationSubscriber decides what
    # to do about it. Published only when the number itself changed, so the
    # verdict the check writes back cannot trigger another check.
    def publish_number_changed
      return unless saved_changes.key?('value') || saved_changes.key?('kind')

      publish_event('tax_identifier.number_changed')
    end

    # Registrations exist only on legal-entity nodes — a division's purchases
    # read theirs through the legal entity.
    def company_is_legal_entity
      return unless owner.is_a?(Spree::Company)
      return if owner.legal_entity?

      errors.add(:owner, :must_be_legal_entity)
    end
  end
end
