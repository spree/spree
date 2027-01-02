module Spree
  # A business customer's evidence that some or all of its purchases are not
  # taxed — a resale certificate, a government exemption, a charity's own-use
  # claim. Resolved into ephemeral {Spree::TaxExemption} entries at estimate
  # time; the zero-amount tax rows a provider writes are the durable record of
  # what was claimed.
  #
  # Scoped by jurisdiction rather than duplicated per branch: a certificate
  # valid in one state and not the next is the ordinary case, and the country
  # and state columns say exactly where it holds.
  class TaxExemptionCertificate < Spree.base_class
    publishes_events :submitted, :verified, :revoked

    has_prefix_id :cert

    include Spree::HasStatus
    include Spree::Metadata

    # A status column moved between values by a workflow — never a callback,
    # and never a state machine.
    has_status :pending, :verified, :expired, :revoked, default: :pending

    belongs_to :company, class_name: 'Spree::Company', inverse_of: :tax_exemption_certificates
    belongs_to :tax_exemption_reason, class_name: 'Spree::TaxExemptionReason', inverse_of: :tax_exemption_certificates
    belongs_to :verified_by, class_name: Spree.admin_user_class.to_s, optional: true
    # The member who sent it from the storefront. Empty for one staff added,
    # and once that customer is erased.
    belongs_to :submitted_by, class_name: Spree.customer_class.to_s, optional: true

    validates :certificate_number, presence: true
    # Certificates exist only on legal-entity nodes — a division's purchases
    # read exemption through its legal entity. A validation rather than a
    # schema difference, so a per-division registration can be allowed later
    # by relaxing this alone.
    validate :company_is_legal_entity
    # Checked when the reason is set, not on every save: a reason the merchant
    # retires later leaves the certificates that already record it valid.
    validate :reason_offered_by_store, if: :will_save_change_to_tax_exemption_reason_id?

    # A certificate is a scanned form, not an archive. Bounded because the
    # admin download action reads the whole blob into memory to serve it, so
    # an unbounded upload would be an unbounded allocation per request.
    MAX_DOCUMENT_SIZE = 10.megabytes
    # What a member may send. Staff attach any file, as they always could.
    DOCUMENT_CONTENT_TYPES = %w[application/pdf image/jpeg image/png image/heic image/webp].freeze
    # How many certificates a company may have waiting for review at once.
    MAX_PENDING_SUBMISSIONS = 5

    has_private_document :document, content_types: DOCUMENT_CONTENT_TYPES, max_size: MAX_DOCUMENT_SIZE,
                                    content_types_if: :submitted_by_customer?

    # Members see and download the file they sent. One staff put in its place
    # would be shown to them, and what they sent would be gone.
    validate :sent_document_unchanged, on: :update, if: :submitted_by_customer?

    validates :certificate_number, :issuing_authority, length: { maximum: 255 }, if: :submitted_by_customer?

    # Where the certificate holds, as codes: a blank country_code claims every
    # country, and a country with no state_code claims all of its states.
    # New writes reject unknown codes; a stored one that stops resolving still
    # narrows the certificate to nothing, never widens it to everywhere.
    has_iso_geography
    # A state alone is checked against no country's list, and would match the
    # same code in every country.
    validates :country_code, presence: true, if: -> { submitted_by_customer? && state_code.present? }

    # Expiry is decided here rather than persisted: the date is the fact, and a
    # sweeper writing 'expired' would only restate it. Matches how gift cards
    # and stock reservations treat their own deadlines.
    scope :active, -> { verified.where('expires_at IS NULL OR expires_at > ?', Time.current) }
    scope :expired, -> { where(status: 'expired').or(where('expires_at <= ?', Time.current)) }
    # No address means no jurisdiction to match, which is not the same as
    # "matches the certificates valid everywhere" — a swapped-in resolver
    # calling this without a destination must not be handed a claim.
    scope :for_address, lambda { |address|
      next none if address.nil?

      where(country_code: [address.country_code.presence, nil].uniq).
        where(state_code: [address.state_code.presence, nil].uniq)
    }

    scope :awaiting_review, -> { pending.where(submitted_by_customer: true) }

    self.whitelisted_ransackable_attributes = %w[certificate_number tax_exemption_reason_id status expires_at submitted_by_customer]

    delegate :store, :store_id, to: :company

    # Accepting a certificate is a decision on record; withdrawing it is
    # revocation, not deletion.
    def can_be_deleted?
      !verified?
    end

    # Whether members may take it back: only one they sent, and only until
    # staff decide or the company is closed to them.
    #
    # @return [Boolean]
    def withdrawable?
      submitted_by_customer? && pending? && company.tax_details_open_to_members?
    end

    # Whether it exempts orders now. The status alone can't say: a verified
    # certificate stops counting once its date passes.
    #
    # @return [Boolean]
    def active?
      verified? && !lapsed?
    end

    # Whether the date has passed, regardless of what the column says.
    def lapsed?
      expires_at.present? && expires_at <= Time.current
    end

    # Nothing writes the 'expired' status — the date is the fact — so the
    # predicate and scope HasStatus generated would answer false and empty
    # forever. Both derive instead, the way Spree::GiftCard does, so a caller
    # reaching for the obvious name gets the truth.
    def expired?
      status == 'expired' || lapsed?
    end

    private

    def company_is_legal_entity
      return if company.nil? || company.legal_entity?

      errors.add(:company, :must_be_legal_entity)
    end

    def sent_document_unchanged
      change = attachment_changes['document']
      return if change.nil?
      # Clearing a document that was never sent changes nothing.
      return if change.is_a?(ActiveStorage::Attached::Changes::DeleteOne) && document_attachment.nil?

      errors.add(:document, :document_locked, message: I18n.t('spree.tax_exemption_certificate_document_locked'))
    end

    def reason_offered_by_store
      return if tax_exemption_reason.nil? || company.nil?
      return if tax_exemption_reason.active? && tax_exemption_reason.store_id == store_id

      errors.add(:tax_exemption_reason, :not_offered)
    end
  end
end
