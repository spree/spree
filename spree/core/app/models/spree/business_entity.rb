module Spree
  # A company the store sells as: the legal name, registration number, address
  # and tax registrations printed on its invoices
  # (docs/plans/6.1-invoices-and-receipts.md, Decision 12). A company
  # registered for VAT in several EU countries holds one number per country
  # (Decision 20).
  #
  # A store has one or more. Each market may point at one, so a store selling
  # in several countries invoices from the right company; a market that points
  # at none uses the store's default.
  class BusinessEntity < Spree.base_class
    include Spree::SingleStoreResource
    include Spree::Metadata
    # The id a tax or accounting system knows the company by, such as the
    # company code of its Avalara account.
    include Spree::HasExternalReferences

    has_prefix_id :bent

    NUMBER_TOKEN = '{number}'.freeze
    NUMBER_PADDING = 4
    # What a consumer gets for a sale: a receipt, a full invoice where the
    # country asks for one, or nothing where a fiscal system gives the receipt.
    CONSUMER_DOCUMENTS = %w[receipt invoice none].freeze

    belongs_to :store, class_name: 'Spree::Store', inverse_of: :business_entities
    belongs_to :address, class_name: 'Spree::Address', optional: true, dependent: :destroy
    accepts_nested_attributes_for :address, update_only: true

    has_many :tax_identifiers, class_name: 'Spree::TaxIdentifier', as: :owner, dependent: :destroy, inverse_of: :owner,
                               autosave: true
    has_many :markets, class_name: 'Spree::Market', dependent: :nullify, inverse_of: :business_entity
    # An entity that has issued invoices is kept: they print its details.
    has_many :issued_invoices, class_name: 'Spree::Invoice', as: :issuer, dependent: :restrict_with_error
    has_many :invoice_sequences, class_name: 'Spree::InvoiceSequence', dependent: :destroy, inverse_of: :business_entity

    # How generated documents are numbered. `{year}` and `{month}` are the
    # issue date's; the tokens a format uses decide when its counter restarts.
    preference :invoice_number_format, :string, default: 'INV-{year}-{number}'
    preference :receipt_number_format, :string, default: 'REC-{year}-{number}'
    preference :credit_note_number_format, :string, default: 'CN-{year}-{number}'
    preference :consumer_document, :string, default: 'receipt'
    # What an invoice is called at its head ("VAT invoice", "Tax invoice"),
    # where the country or the merchant wants more than "Invoice".
    preference :invoice_title, :string, default: nil, nullable: true
    # Printed at the foot of every document: bank details, payment terms,
    # the registry that holds the company.
    preference :invoice_footer, :text, default: nil, nullable: true
    exposes_preferences :invoice_number_format, :receipt_number_format, :credit_note_number_format, :consumer_document,
                        :invoice_title, :invoice_footer

    validates :name, presence: true
    validates :consumer_document, inclusion: { in: CONSUMER_DOCUMENTS }
    validates :invoice_title, length: { maximum: 60 }
    validates :invoice_footer, length: { maximum: 1000 }
    validate :number_formats_hold_the_number
    validate :default_stays_set, on: :update

    before_validation :become_first_default, on: :create
    before_save :hold_one_tax_number_per_country, if: :persisted?
    before_destroy :ensure_not_default, prepend: true
    after_save :unset_other_defaults, if: -> { default? && saved_change_to_default? }

    scope :default, -> { where(default: true) }

    self.whitelisted_ransackable_attributes = %w[name registration_number default]

    # The API reads and writes the address under one name. Never an id: an
    # address carries no store of its own.
    def address=(value)
      case value
      when Hash, ActionController::Parameters
        self.address_attributes = value
      when Spree::Address
        super(value.tap { |address| address.owner = self })
      else
        super
      end
    end

    def address_attributes=(attributes)
      super
      address&.owner = self
    end

    # The document a sale gets when nobody chose one: an invoice for a business
    # buyer or one who asked for an invoice, otherwise what this company
    # gives consumers.
    #
    # @param order [Spree::Order]
    # @return [String, nil] invoice or receipt; nil when consumers get none
    def document_kind_for(order)
      return 'invoice' if order.company_id.present? || order.tax_identifier.present? || order.invoice_requests.exists?

      consumer_document unless consumer_document == 'none'
    end

    # What the entity still lacks to issue a document of this kind: an address
    # always, and a tax number on an invoice or credit note from an EU company,
    # which the VAT Directive requires (Article 226).
    #
    # @param kind [String] invoice | receipt | credit_note
    # @return [Array<Symbol>] :address, :tax_identifier; empty when it can issue
    def missing_details_for(kind)
      missing = []
      missing << :address if address.nil?
      missing << :tax_identifier if kind != 'receipt' && eu_based? && tax_identifiers.none?
      missing
    end

    # @param kind [String] invoice | receipt | credit_note
    # @return [Boolean]
    def can_issue?(kind)
      missing_details_for(kind).empty?
    end

    # @param kind [String] invoice | receipt | credit_note
    # @return [String]
    def number_format_for(kind)
      public_send(:"#{kind}_number_format")
    end

    # Replaces the entity's registrations with the given ones. A number that
    # stays keeps its row, and a corrected one takes over the row of its kind
    # and country. A row an earlier call removed stays removed, and a number
    # this call brings back gets a new one.
    #
    # @param values [Array<Hash>, nil] each with `kind` and `value`
    # @return [void]
    def tax_identifiers_attributes=(values)
      wanted = Array(values).map { |row| Spree::TaxIdentifier.new(row.to_h.with_indifferent_access.slice(:kind, :value)) }
      unclaimed = tax_identifiers.reject(&:marked_for_destruction?)
      unchanged = wanted.map do |row|
        unclaimed.delete(unclaimed.find { |existing| existing.kind == row.kind && existing.value == row.value })
      end

      wanted.zip(unchanged).each do |row, identifier|
        identifier ||= unclaimed.delete(unclaimed.find { |existing| existing.kind == row.kind && existing.country_code == row.country_code })
        identifier ||= tax_identifiers.build(kind: row.kind)
        identifier.value = row.value
      end
      unclaimed.each(&:mark_for_destruction)
    end

    private

    def eu_based?
      code = address&.country_code
      code.present? && ISO3166::Country[code]&.in_eu?.present?
    end

    # Two saves of one entity each validate their own copy of its numbers, so
    # both could add a number for the same country. The numbers are checked
    # once more against what is stored, with the entity's row locked until
    # this save commits.
    def hold_one_tax_number_per_country
      written, kept = tax_identifiers.partition do |identifier|
        identifier.new_record? || identifier.marked_for_destruction? || identifier.changed_for_autosave?
      end
      return if written.empty?

      self.class.unscoped.where(id: id).lock.pick(:id)
      stored = Spree::TaxIdentifier.where(owner: self).where.not(id: written.filter_map(&:id)).lock.to_a
      numbers = written.reject(&:marked_for_destruction?) + stored
      return if stored.map(&:id).sort == kept.map(&:id).sort && numbers.uniq { |number| [number.kind, number.country_code] }.size == numbers.size

      errors.add(:tax_identifiers, :changed_meanwhile)
      throw :abort
    end

    # A store's first company is its default: every market then has one.
    def become_first_default
      self.default = true if store && !store.business_entities.default.exists?
    end

    def number_formats_hold_the_number
      Spree::Invoice::KINDS.each do |kind|
        errors.add(:"#{kind}_number_format", :invalid) unless number_format_for(kind).to_s.include?(NUMBER_TOKEN)
      end
    end

    def default_stays_set
      errors.add(:default, :business_entity_default_required) if default_changed?(from: true, to: false)
    end

    def unset_other_defaults
      self.class.where(store_id: store_id, default: true).where.not(id: id).update_all(default: false, updated_at: Time.current)
    end

    def ensure_not_default
      # A store being deleted takes its entities with it.
      return if !default? || destroyed_by_association

      errors.add(:base, :business_entity_default_required)
      throw :abort
    end
  end
end
