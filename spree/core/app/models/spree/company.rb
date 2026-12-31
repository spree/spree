module Spree
  # A node in a business customer's organization tree — the entity an invoice
  # is addressed to, or one of its organizational units.
  #
  # The tree is self-referential and shallow (depth capped at MAX_DEPTH).
  # Nodes are typed: a +company+ is a legal entity that may hold tax
  # registrations and exemption certificates; a +division+ is an
  # organizational unit that borrows its tax identity from the nearest
  # self-or-ancestor +company+ node (see {#legal_entity}). Roots must be legal
  # entities — a division with no legal-entity ancestor would have no tax
  # identity.
  #
  # Every node owns its member roles (Spree::CompanyRole) and is seeded with
  # an Admin and a Buyer role when created
  # (docs/plans/6.2-company-member-roles.md). Spend limits and approvals live
  # elsewhere: OSS ships the injection points only
  # (docs/plans/6.0-b2b-companies-and-catalogs.md).
  class Company < Spree.base_class
    has_prefix_id :comp

    include Spree::SingleStoreResource
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::HasExternalReferences
    include Spree::HasStatus

    publishes_lifecycle_events
    # Registered from the storefront rather than created by staff.
    publishes_event :registered
    publishes_events :approved, :denied, :suspended, :closed
    self.event_payload_expands = %w[custom_fields]

    KINDS = %w[company division].freeze
    MAX_DEPTH = 5
    BUY_KEY = 'write_company_carts'.freeze
    MANAGE_MEMBERS_KEY = 'write_company_members'.freeze
    READ_ORDERS_KEY = 'read_company_orders'.freeze

    attribute :kind, :string, default: 'company'

    # Moved by the Spree::Companies workflows. A node's own status: whether it
    # may trade also depends on the nodes above it, so ask
    # Spree.company_activation_policy rather than +active?+.
    has_status :pending, :active, :suspended, :denied, :closed, default: :active

    belongs_to :store, class_name: 'Spree::Store', inverse_of: :companies
    belongs_to :parent, class_name: 'Spree::Company', optional: true, inverse_of: :children
    # The customer who registered the company from the storefront. Nil for a
    # company staff created.
    belongs_to :registered_by, class_name: Spree.customer_class.to_s, optional: true
    has_many :children, class_name: 'Spree::Company', foreign_key: :parent_id,
                        inverse_of: :parent, dependent: :destroy

    # The address book: rows the node owns outright, labelled per site. A
    # default is a pointer at one of them rather than a flag on the row, so
    # two entries can never both claim the same default.
    has_many :addresses, class_name: 'Spree::Address', as: :owner, dependent: :destroy
    include Spree::HasAddressBook
    has_address_book bill: :default_bill_address_id, ship: :default_ship_address_id

    belongs_to :default_bill_address, class_name: 'Spree::Address', optional: true
    belongs_to :default_ship_address, class_name: 'Spree::Address', optional: true
    has_many :memberships, class_name: 'Spree::CompanyMembership', dependent: :destroy,
                           inverse_of: :company
    has_many :customers, through: :memberships, class_name: Spree.customer_class.to_s
    # The membership of the customer who registered the company, while they are
    # still a member. One of +memberships+, which removes it. Never saved from
    # here, or giving the company another registrant would hand them this one.
    has_one :registrant_membership, class_name: 'Spree::CompanyMembership', dependent: nil, inverse_of: false, autosave: false,
                                    primary_key: [:id, :registered_by_id], foreign_key: [:company_id, :customer_id]
    has_many :invitations, class_name: 'Spree::CompanyInvitation', dependent: :destroy,
                           inverse_of: :company
    # Declared after memberships and invitations, which go first, and deleted
    # without callbacks: a built-in role refuses deletion on its own, and must
    # not stop its company's.
    has_many :roles, class_name: 'Spree::CompanyRole', dependent: :delete_all, inverse_of: :company

    has_many :catalog_assignments, as: :assignable, class_name: 'Spree::CatalogAssignment',
                                   dependent: :destroy
    has_many :catalogs, through: :catalog_assignments, class_name: 'Spree::Catalog'

    has_many :tax_identifiers, class_name: 'Spree::TaxIdentifier', as: :owner,
                               dependent: :destroy, inverse_of: :owner
    has_many :tax_exemption_certificates, class_name: 'Spree::TaxExemptionCertificate',
                                          dependent: :destroy, inverse_of: :company

    validates :name, presence: true
    validates :kind, inclusion: { in: KINDS }
    validate :parent_in_same_store
    validate :root_must_be_legal_entity
    validate :no_ancestry_cycle
    validate :depth_within_cap
    validate :kind_change_keeps_tax_anchor
    validate :defaults_are_own_addresses

    # prepend: `dependent: :destroy` on children registers its own
    # before_destroy when the association is declared, so without this the
    # subtree would already be deleted by the time the guard reads it — and
    # each child skips its own guard as destroyed_by_association.
    after_create :seed_roles
    before_update :lock_moved_trees, if: :will_save_change_to_parent_id?
    before_destroy :ensure_can_be_deleted, prepend: true

    scope :roots, -> { where(parent_id: nil) }

    # Companies with an exemption certificate members sent and staff have not
    # decided on. Two-state scope: see Spree::Base.ransack_flag for why the cast
    # is done inside the scope.
    scope :with_certificates_awaiting_review, lambda { |*values|
      waiting = Spree::TaxExemptionCertificate.awaiting_review.select(:company_id)

      case Spree::Base.ransack_flag(*values)
      when true then where(id: waiting)
      when false then where.not(id: waiting)
      else all
      end
    }

    # The subtree rooted at the given node(s) — the node itself plus every
    # descendant. A recursive CTE, bounded in practice by MAX_DEPTH, that works
    # on PostgreSQL, MySQL 8 and SQLite.
    #
    # @param nodes [Spree::Company, Integer, Array, ActiveRecord::Relation]
    # @return [ActiveRecord::Relation]
    scope :subtree_of, lambda { |nodes|
      ids = case nodes
            when ActiveRecord::Relation then nodes.ids
            else Array(nodes).map { |node| node.respond_to?(:id) ? node.id : node }
            end
      next none if ids.empty?

      subtree_sql = sanitize_sql_array([<<~SQL.squish, ids])
        WITH RECURSIVE subtree(id) AS (
          SELECT id FROM #{table_name} WHERE id IN (?)
          UNION
          SELECT child.id FROM #{table_name} child
          INNER JOIN subtree ON child.parent_id = subtree.id
        )
        SELECT id FROM subtree
      SQL

      where("#{table_name}.id IN (#{subtree_sql})")
    }

    self.whitelisted_ransackable_attributes = %w[name kind status parent_id po_number_required]
    search_by :name
    self.whitelisted_ransackable_associations = %w[parent children memberships external_references]
    self.whitelisted_ransackable_scopes = %w[with_certificates_awaiting_review]
    self.ransackable_scope_types = { 'with_certificates_awaiting_review' => 'boolean' }
    self.private_ransackable_scopes = { store: %w[with_certificates_awaiting_review] }

    def self.ransackable_scopes_skip_sanitize_args
      super | %w[with_certificates_awaiting_review]
    end

    # A registration reports what is wrong with a tax number under its place in
    # the request (`tax_identifiers[0].value`), which is no attribute.
    TAX_IDENTIFIER_ERROR = /\Atax_identifiers\[\d+\]\.(?<attribute>\w+)\z/

    def self.human_attribute_name(attribute, options = {})
      match = TAX_IDENTIFIER_ERROR.match(attribute.to_s)
      match ? Spree::TaxIdentifier.human_attribute_name(match[:attribute], options) : super
    end

    # The node a buyer browses and buys as when they name none: the single
    # node they hold a membership on. Nil when they hold none, or several —
    # guessing would invoice one business for another's purchase.
    #
    # Deliberately the membership node rather than +Customer#company_standing+,
    # which expands to the whole subtree: a buyer with one membership over a
    # parent with three divisions has standing for four nodes but is still
    # unambiguous, and counting the expansion would refuse to resolve. Where
    # standing covers several nodes the buyer picks one on the cart, and
    # catalogs follow that choice — so what they browse, what they are charged
    # and how much they must take all agree.
    #
    # Scoped to the store: a membership at a company in another store must
    # never resolve to that business here, and its agreement decide this sale.
    #
    # Only companies the activation policy answers active for count: a buyer
    # whose second membership is on a company not yet active is still
    # unambiguous, and an inactive company must not price or exempt a sale
    # (docs/plans/6.2-b2b-company-self-registration.md).
    #
    # @param store [Spree::Store, nil]
    # @param customer [Object, nil]
    # @return [Spree::Company, nil]
    def self.sole_standing_for(store:, customer:)
      policy = Spree.company_activation_policy
      # Lazy, so a policy that reads the database is asked about no more
      # companies than "exactly one, or not" needs.
      active_companies = purchasable_for(store: store, customer: customer).lazy.select { |company| policy.active?(company) }.first(2)

      active_companies.one? ? active_companies.first : nil
    end

    # The companies the customer holds a membership on and may buy for,
    # whether or not the activation policy lets them trade.
    #
    # @param store [Spree::Store, nil]
    # @param customer [Object, nil]
    # @return [Array<Spree::Company>]
    def self.purchasable_for(store:, customer:)
      return [] if store.nil?
      # Matching a bare id would resolve a company for anything answering
      # #id — an admin user sharing an id with a customer, a value object off
      # a request — so the type is checked rather than assumed. Standing is a
      # customer's fact about a business, and nothing else has it.
      return [] unless customer.is_a?(Spree.customer_class)

      # Counting keys inherited from a membership higher up: a member who may
      # not buy browses and buys as an individual. A customer holds a handful
      # of memberships at most, so the keys are read in Ruby, where write
      # implies read, and from one load, as every priced request on a
      # +company_required+ channel asks this.
      memberships = Spree::CompanyMembership.
                    eager_load(:company, :role).
                    where(customer_id: customer.id, table_name => { store_id: store.id }).to_a
      buying_node_ids = memberships.select { |membership| membership.granted_keys.include?(BUY_KEY) }.map(&:company_id)
      return [] if buying_node_ids.empty?

      memberships.map(&:company).uniq.select do |company|
        company.id.in?(buying_node_ids) || company.ancestors.any? { |node| node.id.in?(buying_node_ids) }
      end
    end

    # @return [Array<Spree::Company>] parent chain, nearest first (leaf → root)
    def ancestors
      chain = []
      node = parent
      # The walk is bounded so a cycle written behind the validation's back
      # (raw SQL, a race) degrades to a truncated chain rather than a hang.
      while node && chain.length < MAX_DEPTH
        chain << node
        node = node.parent
      end
      chain
    end

    # @return [Array<Spree::Company>] self first, then the parent chain
    def self_and_ancestors
      [self, *ancestors]
    end

    # @return [Spree::Company] the top of this node's tree
    def root
      self_and_ancestors.last
    end

    # Whether the company can't trade yet because the customer who registered
    # it hasn't confirmed their email address. Every store asks for this. A
    # registrant who has left the company no longer holds it back: whoever is
    # in it now was added by staff or invited by someone who had confirmed.
    #
    # @return [Boolean]
    def awaiting_email_confirmation?
      return false if registered_by_id.nil?

      registrant = registrant_membership&.customer
      registrant.present? && !registrant.email_confirmed?
    end

    # Whether this customer is the one whose unconfirmed email address holds
    # the company back, through a company above it included: the tree rule of
    # {Spree::Companies::ActivationPolicy}. Not once any of them was denied,
    # suspended or closed: confirming would not bring the company back.
    #
    # @param customer [Object, nil]
    # @return [Boolean]
    def awaiting_email_confirmation_from?(customer)
      return false if customer.nil? || customer.email_confirmed?

      nodes = self_and_ancestors
      nodes.all? { |node| node.active? || node.pending? } &&
        nodes.any? { |node| node.registered_by_id == customer.id && node.awaiting_email_confirmation? }
    end

    # @return [ActiveRecord::Relation] this node and everything below it
    def self_and_descendants
      self.class.subtree_of(self)
    end

    # @return [ActiveRecord::Relation] everything below this node
    def descendants
      self_and_descendants.where.not(id: id)
    end

    # Distinct members across each node's whole subtree, for many nodes in
    # one query.
    #
    # @param company_ids [Array] the subtree roots
    # @return [Hash{Integer => Integer}] member count by root id; roots with none are absent
    def self.members_counts_for(company_ids)
      return {} if company_ids.empty?

      membership_table = Spree::CompanyMembership.table_name
      subtree_sql = sanitize_sql_array([<<~SQL.squish, company_ids])
        WITH RECURSIVE subtree(root_id, id) AS (
          SELECT id, id FROM #{table_name} WHERE id IN (?)
          UNION
          SELECT subtree.root_id, child.id FROM #{table_name} child
          INNER JOIN subtree ON child.parent_id = subtree.id
        )
        SELECT root_id, id FROM subtree
      SQL

      Spree::CompanyMembership.
        joins("INNER JOIN (#{subtree_sql}) company_subtree ON company_subtree.id = #{membership_table}.company_id").
        group('company_subtree.root_id').
        distinct.count(:customer_id)
    end

    # On a lazily preloaded list, the first call counts every node of the
    # list at once.
    #
    # @return [Integer]
    def members_count
      return @members_count if defined?(@members_count)

      siblings = lazy_preload_context&.records&.grep(self.class)
      if siblings.blank?
        return Spree::CompanyMembership.where(company_id: self_and_descendants.select(:id)).
            distinct.count(:customer_id)
      end

      counts = self.class.members_counts_for(siblings.map(&:id))
      siblings.each { |company| company.preloaded_members_count = counts.fetch(company.id, 0) }
      @members_count
    end

    # The single tax anchor: the nearest self-or-ancestor +company+ node. Tax
    # identifiers and exemption certificates are always read through it, and
    # the walk stops at the first legal entity whether or not it holds
    # anything — a subsidiary with no VAT id has no VAT id, it does not borrow
    # its parent's.
    #
    # @return [Spree::Company, nil]
    def legal_entity
      self_and_ancestors.find { |node| node.kind == 'company' }
    end

    # @return [Boolean] whether this node is a legal entity
    def legal_entity?
      kind == 'company'
    end

    # Whether members may change the company's tax details from the storefront.
    # One waiting for approval may, since staff review them, and so may a
    # suspended one, which may have to correct them. A denied or closed one has
    # no more business with the store.
    #
    # @return [Boolean]
    def tax_details_open_to_members?
      !denied? && !closed?
    end

    # Why members may not change this node's tax details, if they may not.
    #
    # @return [Symbol, nil] `:company_not_legal_entity`, `:company_closed` or nil
    def tax_details_refusal
      return :company_not_legal_entity unless legal_entity?

      :company_closed unless tax_details_open_to_members?
    end

    # @return [Boolean] whether this node is an organizational unit
    def division?
      kind == 'division'
    end

    # @return [Integer] 1 for a root, growing downward, capped by MAX_DEPTH
    def depth
      ancestors.length + 1
    end

    # Whether the node can be destroyed. Deleting takes the whole subtree
    # (+dependent: :destroy+ on children), and there is no foreign key behind
    # +spree_orders.company_id+ — so a placed order anywhere below would be
    # left pointing at nothing, losing the tax anchor that explains how it
    # was taxed. Carts are not counted: an in-flight basket is not a record
    # anyone has to explain later, and the column simply clears.
    #
    # @return [Boolean]
    def can_be_deleted?
      !store.orders.where(company_id: self_and_descendants.select(:id)).exists?
    end

    def read_attribute_for_validation(attribute)
      TAX_IDENTIFIER_ERROR.match?(attribute.to_s) ? nil : super
    end

    # Creates the Admin and Buyer roles this company lacks. Run on create, and
    # again before its roles are listed, for a company inserted without
    # callbacks (an import, or an instance still on an older release).
    def seed_roles
      admin_role && buyer_role
    end

    # @return [Spree::CompanyRole] the seeded role holding every company key
    def admin_role
      seeded_role(Spree::CompanyRole::ADMIN, Spree.permissions.grantable_keys(Spree::CompanyRole::AUDIENCE))
    end

    # @return [Spree::CompanyRole] the seeded role every new member gets
    def buyer_role
      seeded_role(Spree::CompanyRole::BUYER, Spree::CompanyRole::BUYER_PERMISSIONS)
    end

    # What a customer may do on this node: the union of the keys of every
    # membership they hold on it or on a node above it. Model code with no
    # request asks here; the Store API asks Spree::Storefront::AccessPolicy,
    # which answers every node from one load.
    #
    # @param customer [Object, nil]
    # @return [Array<String>]
    def permission_keys_for(customer)
      return [] unless customer.is_a?(Spree.customer_class)

      Spree::CompanyMembership.
        where(customer_id: customer.id, company_id: self_and_ancestors.map(&:id)).
        eager_load(:role).
        flat_map(&:granted_keys).uniq
    end

    # The same keys, read with a lock on the memberships and their roles, so
    # neither changes before the caller's transaction ends.
    #
    # @param customer_id [Integer]
    # @return [Array<String>]
    def locked_permission_keys_for(customer_id)
      locked_memberships(customer_id: customer_id).flat_map(&:granted_keys).uniq
    end

    # @param customer [Object, nil]
    # @return [Boolean] whether the customer may buy for this node
    def purchasable_by?(customer)
      permission_keys_for(customer).include?(BUY_KEY)
    end

    # Why the customer may not buy for this node now, or nil when they may.
    # The one rule for naming a company, on a cart or on a catalog read.
    # `:not_active` is only told to someone who may buy for it.
    #
    # @param customer [Object, nil]
    # @return [Symbol, nil] `:invalid`, `:not_active` or nil
    def purchase_refusal_for(customer)
      return :invalid unless purchasable_by?(customer)

      :not_active unless Spree.company_activation_policy.active?(self)
    end

    # Whether someone could still manage this company's members after a
    # membership changes to +role+, or is removed when +role+ is nil. Only a
    # member who manages them now can be the last one, so a Buyer can always
    # leave. Reads the managers with a lock, so call it inside a transaction.
    #
    # @param membership [Spree::CompanyMembership]
    # @param role [Spree::CompanyRole, nil]
    # @return [Boolean]
    def keeps_member_manager?(membership, role: nil)
      return true if role&.granted_keys&.include?(MANAGE_MEMBERS_KEY)

      managers = locked_memberships.select { |other| other.granted_keys.include?(MANAGE_MEMBERS_KEY) }
      return true if managers.none? { |other| other.customer_id == membership.customer_id }

      managers.any? { |other| other.id != membership.id }
    end

    # The default billing/shipping rows for checkout prefill, falling back to
    # the nearest ancestor's when this node has none. Nothing is resolved
    # implicitly at order time — the order's own address columns are the truth.
    #
    # @return [Spree::Address, nil]
    def default_billing_address
      default_address(:default_bill_address)
    end

    # @return [Spree::Address, nil]
    def default_shipping_address
      default_address(:default_ship_address)
    end

    # Everything this node may ship to: its own sites and the ones it inherits
    # from the nodes above it — the same chain its default address is
    # prefilled from, and the one checkout accepts an address id from.
    #
    # Deliberately wider than {#addresses}: a division reads its headquarters'
    # entries but keeps none of them, so this is a reading list and never a
    # write target.
    #
    # @return [ActiveRecord::Relation]
    def address_book
      Spree::Address.not_deleted.where(owner_type: 'Spree::Company', owner_id: self_and_ancestors.map(&:id))
    end

    protected

    def preloaded_members_count=(count)
      @members_count = count
    end

    private

    # Locking reads, so MySQL's repeatable read sees what was committed while
    # the caller waited. Roles are locked too: an edit to a role changes what
    # every membership holding it grants.
    def locked_memberships(**conditions)
      memberships = Spree::CompanyMembership.where(company_id: self_and_ancestors.map(&:id), **conditions).lock.to_a
      ActiveRecord::Associations::Preloader.new(
        records: memberships, associations: :role, scope: Spree::CompanyRole.order(:id).lock
      ).call
      memberships
    end

    # Matched without case, like the name's uniqueness check, so a role
    # stored as "Buyer" is found rather than created again and refused.
    def seeded_role(name, permissions)
      roles.find_by(Spree::CompanyRole.arel_table[:name].lower.eq(name)) ||
        roles.create_with(permissions: permissions).find_or_create_by!(name: name)
    end

    # The storefront's member checks read inherited keys while holding the
    # tree root's lock, so a move locks this node and both its old and new
    # parent chains, roots included, lowest id first, and never lands in the
    # middle of one. If another move changed either chain before the locks
    # were held, this one is refused rather than retried, which could lock in
    # the other order. The parents are compared as the locking read returns
    # them: a plain read could come from the query cache or, on MySQL, from
    # the transaction's older snapshot.
    def lock_moved_trees
      parents = moved_tree_parents
      locked = self.class.where(id: parents.keys).order(:id).lock.pluck(:id, :parent_id).to_h
      return if locked == parents

      errors.add(:parent, :moved, message: I18n.t('spree.company_tree_changed'))
      throw(:abort)
    end

    # @return [Hash{Integer => Integer, nil}] parent id by node id, for this
    #   node and everything above its old and new parents
    def moved_tree_parents
      chains = self.class.find([parent_id_in_database, parent_id].compact).flat_map(&:self_and_ancestors)
      chains.to_h { |node| [node.id, node.parent_id] }.merge(id => parent_id_in_database)
    end

    def ensure_can_be_deleted
      # Descendants are destroyed by the association, and the root's own guard
      # already covered the whole subtree; the store's destruction cascades
      # past this the same way it does for markets.
      return if destroyed_by_association
      return if can_be_deleted?

      errors.add(:base, :cannot_destroy_with_orders)
      throw(:abort)
    end

    def default_address(attribute)
      self_and_ancestors.each do |node|
        address = node.public_send(attribute)
        # A row soft-deleted before destroy began handing slots over can
        # still be pointed at; it is gone from the book, so look further up.
        return address if address && address.deleted_at.nil?
      end
      nil
    end

    # A default must point at an address this node owns — otherwise it would
    # prefill checkout with another node's site.
    def defaults_are_own_addresses
      [:default_bill_address, :default_ship_address].each do |attribute|
        address = public_send(attribute)
        next if address.nil?
        next if address.owner_type == 'Spree::Company' && address.owner_id == id

        errors.add(attribute, :invalid)
      end
    end

    def parent_in_same_store
      return if parent.nil? || store_id.nil?
      return if parent.store_id == store_id

      errors.add(:parent, :invalid)
    end

    def root_must_be_legal_entity
      return if parent_id.present? || kind == 'company'

      errors.add(:kind, :root_must_be_legal_entity)
    end

    def no_ancestry_cycle
      return if parent_id.blank?

      if parent_id == id || (persisted? && parent.self_and_ancestors.any? { |node| node.id == id })
        errors.add(:parent, :cycle)
      end
    end

    # Depth is validated for the whole subtree, not just this node —
    # re-parenting a branch must not push its leaves past the cap.
    def depth_within_cap
      return if parent.nil?
      return if errors[:parent].any? # a cycle makes depth meaningless

      new_depth = parent.depth + 1
      if new_depth + subtree_height > MAX_DEPTH
        errors.add(:parent, :too_deep)
      end
    end

    # Levels below this node (0 for a leaf), walked breadth-first. Bounded by
    # MAX_DEPTH, so the walk stays cheap.
    def subtree_height
      return 0 if new_record?

      height = 0
      level = [self]
      while height < MAX_DEPTH
        level = store.companies.where(parent_id: level.map(&:id)).to_a
        break if level.empty?

        height += 1
      end
      height
    end

    # A legal entity that holds registrations or certificates cannot become a
    # division — its purchases would silently lose their tax identity. Nor can
    # one that anchors division children: their legal_entity would silently
    # re-resolve to a higher ancestor, changing the registration and
    # certificates applied to their future purchases.
    def kind_change_keeps_tax_anchor
      return unless persisted? && will_save_change_to_kind? && kind == 'division'

      if tax_identifiers.exists? || tax_exemption_certificates.exists?
        errors.add(:kind, :holds_tax_registrations)
      elsif children.where(kind: 'division').exists?
        errors.add(:kind, :anchors_descendant_divisions)
      end
    end
  end
end
