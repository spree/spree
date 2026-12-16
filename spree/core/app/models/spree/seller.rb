# frozen_string_literal: true

module Spree
  # A selling party on a marketplace: the store is the tenant, the seller is a
  # seller within it (docs/plans/6.0-multi-vendor-marketplace.md).
  #
  # A seller owns roles, so its team is the people holding them — the same
  # machinery the store's own back office uses, pointed at the seller.
  class Seller < Spree.base_class
    has_prefix_id :sel

    acts_as_paranoid

    include Spree::SingleStoreResource
    include Spree::UserManagement
    include Spree::TranslatableResource
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::MemoizedData
    include Spree::SanitizableRichText
    # The seller's account with whichever provider pays them — see
    # #payout_account_reference.
    include Spree::HasExternalReferences

    MEMOIZED_METHODS = %w[onboarding_requirements onboarding_progress products_count_by_status returns_location].freeze

    publishes_lifecycle_events
    publishes_events :approved, :invited, :onboarding_reopened, :onboarding_started, :rejected,
                     :submitted_for_review, :suspended

    # Where a seller is in its life on the marketplace. Transitions belong to
    # workflows (Spree::Sellers::Approve and friends) rather than a state
    # machine: approving sends mail and provisions payouts, which is exactly
    # the work that must not run inside a save callback.
    #
    #   pending → invited → onboarding → ready_for_review → approved
    #
    # `approve` also lifts a suspension, and a rejected seller can be revived,
    # so the reachable set is deliberately wider than that line suggests.
    include Spree::HasStatus

    # What a merchant names a seller by in place of its id (see
    # Spree::AgentTools::RecordReference).
    def self.reference_column = 'slug'
    has_status :pending, :invited, :canceled, :onboarding, :ready_for_review,
               :approved, :rejected, :suspended, default: :pending

    # The storefront lists approved sellers only, and a seller's contact
    # address is back-office data.
    self.whitelisted_ransackable_attributes = %w[status contact_email]
    search_by :name
    self.private_ransackable_attributes = { store: %w[status contact_email], seller: %w[status contact_email] }

    # Who remits consumer tax on this seller's sales. `seller` means they are
    # merchant of record; `platform` is the marketplace-facilitator case, and
    # only Enterprise decides a seller belongs there — core just reads it.
    TAX_REMITTANCES = %w[seller platform].freeze
    PAYOUT_INTERVALS = %w[daily weekly biweekly monthly manual].freeze

    TRANSLATABLE_FIELDS = %i[name about].freeze
    RICH_TEXT_TRANSLATABLE_FIELDS = %i[about].freeze
    translates(*TRANSLATABLE_FIELDS, column_fallback: Spree.mobility_column_fallback)

    self::Translation.class_eval do
      include Spree::SanitizableRichText
      sanitizes_rich_text :about

      acts_as_paranoid
      # A deleted seller's translations still have to render — its storefront
      # profile outlives the row for as long as anything links to it.
      default_scope { unscope(where: :deleted_at) }
    end

    #
    # Associations
    #
    # The address knows it is a seller's from its owner, so it is read back
    # with the business rules — no personal name insisted on, the company line
    # required. Not `dependent: :destroy`: a seller is paranoid, so destroy is
    # a soft delete, and taking the address with it would hard-delete a row
    # historical commission invoices still point at.
    belongs_to :billing_address, class_name: 'Spree::Address', optional: true

    # `update_only` edits the existing row rather than building a replacement
    # and orphaning it; the association carries the saving and validation that
    # go with it.
    accepts_nested_attributes_for :billing_address, update_only: true

    # The API reads and writes this under one name, so the writer takes the
    # attributes a client sends as well as a record. Never an id: an address
    # carries no store of its own, so binding one by id would reach another
    # store's rows.
    def billing_address=(value)
      case value
      when Hash, ActionController::Parameters
        self.billing_address_attributes = value
      when Spree::Address
        super(value.tap { |address| address.owner = self })
      else
        super
      end
    end

    # The seller holds the foreign key, so nothing on the address side says
    # whose it is — an association cannot declare that for us. This is the one
    # path Rails builds the row on, so it is where the row is told, and what
    # it asks for follows: no personal name, the company line required.
    def billing_address_attributes=(attributes)
      super
      billing_address&.owner = self
    end

    # The address fields a stock location keeps on itself, as the API names
    # them. A location is a place rather than a person, so it has no name or
    # label of its own.
    RETURNS_ADDRESS_FIELDS = %w[company address1 address2 city postal_code country_code state_code state_name
                                phone].freeze

    # The API writes the returns address inline, like the billing address. It
    # is the returns location's own address, so it lands on that location — a
    # new one for a seller who has none — and a received return still restocks
    # somewhere the catalog knows. Saved with the seller, in its transaction.
    def returns_address=(attributes)
      attributes = attributes.to_h.stringify_keys.slice(*RETURNS_ADDRESS_FIELDS)
      attributes['zipcode'] = attributes.delete('postal_code') if attributes.key?('postal_code')

      # Not built through the association: that would validate and save it a
      # second time, under a generic "stock locations is invalid".
      location = returns_location ||
                 Spree::StockLocation.new(active: true, returns_enabled: true, propagate_all_variants: false)
      # A state belongs to its country, so a new country drops the old state
      # unless one comes with it.
      if attributes.key?('country_code') && attributes['country_code'].to_s.upcase != location.country_code.to_s.upcase
        attributes = { 'state_code' => nil, 'state_name' => nil }.merge(attributes)
      end
      location.assign_attributes(attributes)
      @returns_location = @pending_returns_location = location
    end

    validate :validate_returns_location, if: -> { @pending_returns_location }
    after_save :save_returns_location, if: -> { @pending_returns_location }

    # Where this seller keeps stock, and so where their returns land. Released
    # rather than destroyed for the same reason products are: the operator
    # decides what becomes of a departed seller's inventory.
    has_many :stock_locations, class_name: 'Spree::StockLocation', dependent: :nullify,
                               inverse_of: :seller

    # How this seller ships: their own methods, priced and retired by them,
    # against the marketplace's profiles and zones
    # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
    #
    # Deliberately NOT `dependent: :nullify`, unlike stock locations: a nil
    # `seller_id` IS the marketplace's own method, so releasing a departed
    # seller's rows would hand the operator their pricing and start quoting it
    # on first-party packages. The seller is paranoid, so the rows keep
    # pointing at a record that still resolves; retiring them is the
    # operator's call.
    has_many :delivery_methods, class_name: 'Spree::DeliveryMethod', dependent: nil,
                                inverse_of: :seller

    # What this seller packs their goods into: their own boxes, cartons and
    # pallets, beside the marketplace's shared vocabulary they may also use
    # (docs/plans/6.0-seller-package-types.md).
    #
    # `dependent: nil` for the same reason as delivery methods above: a nil
    # `seller_id` IS the marketplace's row, so nullifying a departed seller's
    # rows would give the operator a second default box and start quoting this
    # seller's tare on first-party parcels.
    has_many :package_types, class_name: 'Spree::PackageType', dependent: nil,
                             inverse_of: :seller

    # The box this seller's parcels are quoted with. Nil until they record
    # one, and `Stock::Package` then falls back to the marketplace's.
    has_one :default_package_type, -> { where(default: true) }, class_name: 'Spree::PackageType',
            dependent: nil, inverse_of: :seller

    # The seller's tax registrations — the VAT number the commission invoice
    # needs, with the validation verdict and evidence the model carries.
    #
    # Deliberately not `dependent: :destroy`, for the same reason as the
    # billing address above: a seller is paranoid, so destroy is a soft
    # delete, while a TaxIdentifier is not — cascading would permanently
    # erase the evidence behind commission invoices already issued, which is
    # exactly what it exists to preserve.
    has_many :tax_identifiers, class_name: 'Spree::TaxIdentifier', as: :owner,
                               dependent: nil, inverse_of: :owner

    # Invoices issued in the seller's name, for their seller orders. Kept when
    # the seller is soft-deleted, like the legal identity they print.
    has_many :issued_invoices, class_name: 'Spree::Invoice', as: :issuer, dependent: nil

    # Products and stock survive the seller leaving: the operator decides what
    # happens to a departed seller's catalog, so it is never cascade-deleted.
    # Both levels are released — a variant can carry the seller on its own
    # (the shared catalog), and one left pointing at a departed seller would
    # read as first-party to the buy box while its id still said otherwise.
    has_many :products, class_name: 'Spree::Product', dependent: :nullify
    has_many :variants, class_name: 'Spree::Variant', dependent: :nullify

    # What this seller has been charged. Deliberately neither destroyed nor
    # nullified when the seller goes: a seller is paranoid, so it is still
    # there to be read, and a settlement record that forgot who owed it would
    # be worse than no record at all.
    has_many :commission_lines, class_name: 'Spree::CommissionLine', dependent: nil

    # This seller's own orders — the child orders a split checkout produced,
    # and whole orders on a single-seller checkout. Left alone when the seller
    # goes, for the same reason as commission lines: a completed sale outlives
    # the party that made it.
    has_many :orders, class_name: 'Spree::Order', dependent: nil
    has_many :payment_splits, through: :orders, class_name: 'Spree::PaymentSplit', source: :payment_splits

    # The two levels of the fund ledger: what this seller has earned, and what
    # has been settled to them. Left alone when the seller goes, for the same
    # reason as their orders and commission — money that moved is a fact about
    # the past.
    has_many :seller_transfers, class_name: 'Spree::SellerTransfer', dependent: nil
    has_many :seller_payouts, class_name: 'Spree::SellerPayout', dependent: nil
    # CSV files this seller asked for. Destroyed with the seller: an export is
    # a copy of records held elsewhere, so nothing is lost by dropping it, and
    # a file of one seller's orders should not outlive them.
    has_many :exports, class_name: 'Spree::Export', dependent: :destroy_async, inverse_of: :seller

    # What this seller has done about the marketplace's requirements — their
    # attestations, the documents they uploaded, what the operator made of
    # them. Goes with the seller, since it means nothing without them.
    has_many :requirement_submissions, class_name: 'Spree::SellerRequirementSubmission',
                                       dependent: :destroy, inverse_of: :seller

    # This seller's own legal documents — shipping, returns, whatever the
    # marketplace asks of them. Unlike a store, a seller is born with none:
    # what they must publish is a `SellerRequirements::Policy` decision, not
    # a set of empty rows every seller carries whether or not it applies.
    has_many :policies, class_name: 'Spree::Policy', dependent: :destroy, as: :owner

    #
    # Attachments
    #
    has_one_attached :logo, service: Spree.public_storage_service_name
    has_one_attached :square_logo, service: Spree.public_storage_service_name
    has_one_attached :cover_photo, service: Spree.public_storage_service_name
    signed_id_attachments :logo, :square_logo, :cover_photo

    #
    # Validations
    #
    validates :name, presence: true
    # Scoped to the store, not global: two marketplaces on one installation
    # may each have a "sparks". Backed by the unique index on the pair.
    validates :slug, presence: true,
                     uniqueness: { scope: [*spree_base_uniqueness_scope, :store_id], case_sensitive: false }
    validates :tax_remittance, inclusion: { in: TAX_REMITTANCES }
    validates :payouts_schedule_interval, inclusion: { in: PAYOUT_INTERVALS }, allow_nil: true
    validates :minimum_payout_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

    has_spree_rich_text :about

    #
    # Scopes
    #
    scope :sellable, -> { approved.where(holiday_mode_until: [nil, ..Time.current]) }

    #
    # Callbacks
    #
    before_validation :normalize_slug
    # Each of the store's role definitions gets a row on the new seller. The
    # store is locked first, as a new definition does, so a seller and a
    # definition created at the same moment still see each other.
    before_create :lock_store_for_seller_roles
    after_create :link_seller_roles
    # Roles refuse to be destroyed while anyone still holds them, which is
    # right when a role is deleted on its own and wrong when the whole seller
    # goes: its roles govern nothing else. Dissolving the team first lets the
    # cascade through, so an invited seller stays deletable.
    before_destroy :dissolve_team, prepend: true
    # Runs before the products are released, so it still finds them.
    before_destroy :refresh_released_products, prepend: true
    # A seller is paranoid, so the row and its slug outlive the destroy. The
    # slug's unique index does not know about `deleted_at`, so the slug is
    # released for a new seller rather than reserved by a departed one.
    after_destroy :punch_slug

    # Which audience of the permission catalog this seller's own super-role is
    # born holding. A seller's role cannot take the store super-role's
    # short-circuit (`Role#admin?` requires `staff?`), so without these keys
    # whoever runs the seller would hold nothing and every endpoint on their
    # own panel would refuse them.
    #
    # @return [Symbol]
    def role_audience
      :seller
    end

    # Whether the seller is currently away. The catalog stays visible; what
    # stops is selling.
    #
    # @return [Boolean]
    def on_holiday?
      holiday_mode_until.present? && holiday_mode_until > Time.current
    end

    # Whether customers may buy from this seller right now.
    #
    # @return [Boolean]
    def sellable?
      approved? && !on_holiday?
    end

    # @return [Boolean]
    def terms_accepted?
      terms_accepted_at.present?
    end

    # What the marketplace still owes this seller in one currency.
    #
    # Derived rather than stored: it is the whole point of keeping both ledger
    # levels, and a column would be a second answer that could disagree with
    # the rows. Per currency because nothing is ever converted — a seller
    # trading in two currencies accrues two balances and is paid twice.
    #
    # Only settlements known to have completed count against it, so one whose
    # outcome was never established still reads as owed. That is the honest
    # answer while nobody knows, and it cannot be paid twice by mistake: those
    # earnings stay claimed by the settlement holding them until it resolves.
    #
    # Answered in the currency the money can actually be sent in: a seller whose
    # account settles in another currency is owed what their account holds, not
    # what the sale was priced in.
    #
    # @param currency [String] a settlement currency
    # @return [BigDecimal]
    def balance(currency)
      earnings = seller_transfers.completed.settling_in(currency)

      earnings.settlement_total -
        earnings.joins(:payout).merge(Spree::SellerPayout.completed).settlement_total
    end

    # The currencies this seller can actually be paid in — the ones their
    # account settles in, which is not the same as the ones they sold in.
    #
    # @return [Array<String>]
    def payable_currencies
      seller_transfers.unsettled.settlement_currencies
    end

    # The seller's position in every currency they have earned or been paid
    # in, for the ledger screens. Empty before their first fulfilled sale.
    #
    # Only rows that contribute a figure decide the list: a currency whose
    # every transfer failed would otherwise show a row of zeros on a money
    # screen, which reads as a balance rather than as nothing having happened.
    #
    # One position per (sale currency, settlement currency) pair, so a seller
    # who sells in dollars and banks in pounds sees both sides of the one
    # relationship rather than two unrelated ledgers.
    #
    # @return [Array<Spree::SellerBalance>]
    def balances
      Spree::SellerBalance.all_for(self)
    end

    # The seller's account with whichever provider pays them — a Stripe Connect
    # `acct_…`, or whatever a SEPA or PayPal provider issues.
    #
    # Kept as an external reference rather than a column because that is
    # exactly what it is: this seller's identity in somebody else's system.
    # Keying it by the provider means a marketplace that migrates keeps the old
    # account on the record instead of overwriting it, and the reverse lookup a
    # webhook needs — "which seller is acct_123?" — is a uniquely indexed read
    # rather than a scan.
    #
    # @param provider [Class] the payout provider whose account is wanted;
    #   defaults to the one the store is configured to pay through
    # @return [String, nil]
    def payout_account_reference(provider = store.payout_provider_class)
      external_id_for(provider.reference_system)
    end

    # Records the account a provider issued this seller.
    #
    # @param provider [Class] the provider that issued it — stated by the
    #   caller rather than read from the store, since a gem writes the account
    #   it minted whatever the store is currently configured to pay through
    # @param account_reference [String, nil] blank forgets the account
    # @return [void]
    def set_payout_account_reference(provider, account_reference)
      set_external_id(provider.reference_system, account_reference)
    end

    # A seller keeps no clock of their own: a date means whatever the
    # marketplace says it means, so their panel reads timestamps in the
    # store's zone rather than in whichever one their browser sits in.
    delegate :preferred_timezone, :timezone, to: :store, allow_nil: true

    # Sellers holding an account with one provider, for the reverse lookup a
    # provider webhook does — it knows the account, not the seller.
    #
    # @param store [Spree::Store]
    # @param provider [Class]
    # @param account_reference [String]
    # @return [ActiveRecord::Relation]
    def self.with_payout_account(store, provider, account_reference)
      store.sellers.with_external_id(provider.reference_system, account_reference)
    end

    # Whether a provider says this seller may be sent money yet.
    #
    # A marketplace settling offline never asks, so a seller with no account
    # reference is payable by definition — it is only a provider that executes
    # transfers which can refuse one.
    #
    # @return [Boolean]
    def payouts_enabled?
      return true unless store.payout_provider_class.requires_payout_account?

      payouts_enabled_at.present?
    end

    # What this seller's settlement schedule is, falling back to the store's.
    #
    # @return [String]
    def resolved_payouts_schedule_interval
      payouts_schedule_interval.presence || store.preferred_default_payouts_schedule_interval
    end

    # The balance a settlement must reach before it is worth sending, falling
    # back to the store's. Below it, the balance simply carries to next time.
    #
    # @return [BigDecimal]
    def resolved_minimum_payout_amount
      (minimum_payout_amount || store.preferred_default_minimum_payout_amount).to_d
    end

    # Where customers send returns — this seller's default stock location.
    #
    # A location rather than a loose address because a received return has to
    # restock somewhere the catalog believes in: stock movements anchor to a
    # location, so an address alone would leave the goods arriving nowhere.
    #
    # @return [Spree::StockLocation, nil]
    # Where this seller's goods come back to. Prefers a location that accepts
    # returns; falls back to any active one, since a seller with none marked
    # still has to receive what customers send back.
    def returns_location
      if stock_locations.loaded? || lazy_preload_context
        return @returns_location ||= returns_location_from_loaded
      end

      @returns_location ||= stock_locations.active.returns_enabled.order_default.first ||
                            stock_locations.active.order_default.first
    end

    # The postal address a shopper is given for returns.
    #
    # Nil until the location is postable: it builds an address from its own
    # columns on demand, so an incomplete one would otherwise answer with a
    # blank address that reads as configured.
    #
    # @return [Spree::Address, nil]
    def returns_address
      location = returns_location
      return unless location&.postable?

      location.address
    end

    # A team is small, so on a list its members are loaded for every seller
    # at once rather than counted one seller at a time.
    #
    # @return [Integer] how many people are on this seller's team
    def users_count
      users.loaded? || lazy_preload_context ? users.to_a.size : users.count
    end

    # @return [Integer] how many products this seller lists
    def products_count
      products_count_by_status.values.sum
    end

    # How many of this seller's products sit in each status, every status
    # present: what the operator reads off a seller to see what is live and
    # what is waiting on them. On a list, one grouped query serves every
    # seller on the page.
    #
    # @return [Hash{String => Integer}]
    def products_count_by_status
      return @products_count_by_status if @products_count_by_status

      blank = Spree::Product::ALL_STATUSES.index_with(0)
      # An unsaved seller has no id, and `seller_id IS NULL` would count the
      # operator's own catalog.
      return blank if new_record?

      siblings = (lazy_preload_context&.records&.grep(self.class).presence || [self]).select(&:persisted?)
      counts = Spree::Product.where(seller_id: siblings.map(&:id)).group(:seller_id, :status).count
      by_seller = counts.group_by { |(seller_id, _status), _count| seller_id }
      siblings.each do |seller|
        seller.preloaded_products_count_by_status = blank.merge(
          by_seller.fetch(seller.id, []).to_h { |(_seller_id, status), count| [status, count] }
        )
      end
      @products_count_by_status
    end

    # Where this seller stands against the marketplace's checklist
    # (docs/plans/6.0-seller-onboarding-requirements.md), for the operator's
    # views of them. Computed on read, never stored: a column would be wrong
    # the moment a product was deleted or a document sent back.
    #
    # Reads the store's checklist off its loaded association when the store
    # was eager-loaded with it (the admin list and profile do), so a page of
    # sellers loads the rows once; a seller reached any other way queries.
    #
    # @return [Array<Spree::SellerRequirementStatus>]
    def onboarding_requirements
      @onboarding_requirements ||= Spree::Sellers::Requirements.new(
        self,
        preloaded: store&.association(:seller_requirements)&.loaded? || false,
        cached: onboarding_requirements_cached
      ).statuses
    end

    # Whether this seller's checklist may answer from what Spree already knows
    # rather than asking a payment provider. Set by a caller rendering many
    # sellers at once, where one network call per row is the difference
    # between a list that loads and one that does not.
    #
    # Deliberately not inferred from the checklist being eager-loaded: a
    # single-seller read shares that preload, and there the operator is
    # looking at exactly this seller and wants the current answer.
    attr_writer :onboarding_requirements_cached

    def onboarding_requirements_cached
      @onboarding_requirements_cached || false
    end

    # @return [Hash{Symbol => Integer}] done and total over the whole
    #   checklist, optional requirements included
    def onboarding_progress
      @onboarding_progress ||= Spree::Sellers::Requirements.progress_of(onboarding_requirements)
    end

    # @return [Boolean] whether nothing required is outstanding
    def onboarding_complete?
      onboarding_requirements.none?(&:blocking?)
    end

    # Replaces a member's roles on this seller. Refused when it would take the
    # owner role from the last owner: only an owner can invite, so the team
    # could not grow again without staff.
    #
    # @param user [Spree.admin_user_class] a member of this seller
    # @param new_roles [Array<Spree::Role>] this seller's roles
    # @return [Boolean] false with an error on :base when refused
    # @raise [ActiveRecord::RecordNotFound] if the user left the team meanwhile
    def replace_member_roles(user, new_roles)
      with_lock do
        raise ActiveRecord::RecordNotFound, 'Team member not found' unless Spree::RoleUser.exists?(user: user, role: roles)

        if new_roles.none?(&:owner?) && last_owner?(user)
          errors.add(:base, :seller_team_last_owner, message: I18n.t('spree.seller_team_last_owner'))
          return false
        end

        replace_user_roles(user, new_roles)
      end
      true
    end

    protected

    def preloaded_products_count_by_status=(counts)
      @products_count_by_status = counts
    end

    private

    # Reported under the names the client sent, so a 422 lands on the field.
    def validate_returns_location
      location = @pending_returns_location
      # Filled in here rather than in the writer: on create, the name and the
      # store may be assigned after the address. The id rather than the
      # record, which would add the location to `stock_locations` and have it
      # validated a second time.
      location.seller_id = id
      location.store ||= store
      location.name ||= name
      return if location.valid?

      # Before the seller has an id, uniqueness compares against the
      # operator's own locations; the save after the seller re-checks it.
      location.errors.delete(:name, :taken) if new_record?
      return if location.errors.empty?

      location.errors.each do |error|
        field = error.attribute == :zipcode ? :postal_code : error.attribute
        errors.import(error, attribute: :"returns_address.#{field}")
      end
    end

    def save_returns_location
      location = @pending_returns_location
      @pending_returns_location = nil
      location.seller_id = id
      return unless location.new_record? || location.changed?

      location.save!
      # A new location is not in a list loaded before it existed, and the
      # returns location is read from that list once the memo clears.
      stock_locations.reset
    end

    # The same choice as the query in {#returns_location}, made over the
    # preloaded locations.
    def returns_location_from_loaded
      active_locations = stock_locations.select(&:active?).sort_by { |location| [location.default? ? 0 : 1, location.name.to_s] }

      active_locations.find(&:returns_enabled?) || active_locations.first
    end


    def normalize_slug
      self.slug = (slug.presence || name).to_s.parameterize.presence
    end

    def punch_slug
      return if frozen?

      update_column(:slug, "deleted-#{slug}-#{SecureRandom.uuid}"[..254])
    end

    def last_owner?(user)
      holders = Spree::RoleUser.where(role: roles.admin)
      holders.exists?(user: user) && holders.where.not(user: user).none?
    end

    def lock_store_for_seller_roles
      Spree::SellerRole.lock_store(store_id)
    end

    def link_seller_roles
      Spree::SellerRole.link_new_seller(self)
    end

    # Memberships and outstanding invitations are what make a role undeletable.
    # They mean nothing once the seller is gone, so they go first.
    def dissolve_team
      Spree::RoleUser.where(role_id: roles.ids).delete_all
      invitations.destroy_all
      roles.each { |role| role.update_columns(mutable: true) unless role.mutable? }
    end

    # Releasing the products skips their callbacks, so this refreshes what
    # reads them: the search document names the seller, and the Store API's
    # filters cache key reads the products' latest update.
    def refresh_released_products
      # Read from the database, as the release is, not from a loaded association.
      product_ids = Spree::Product.where(seller_id: id).ids
      return if product_ids.empty?

      ActiveRecord.after_all_transactions_commit do
        released = Spree::Product.where(id: product_ids)
        released.update_all(updated_at: Time.current)
        released.find_each(&:enqueue_search_index)
      end
    end
  end
end
