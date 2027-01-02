module Spree
  module Storefront
    # Storefront record access in one swappable object. The Store API never
    # consults CanCanCan — customer authorization is ownership, and this
    # policy is where ownership is decided, for any resource:
    #
    # - `readable?` / `writable?` answer per-record access,
    # - `scope` narrows a relation to what the caller may list.
    #
    # The default answer is "the caller owns the record" (guests own
    # nothing); carts and orders specialize it with guest-token access and a
    # completed?-guard on writes. New resources — core or extension — get the
    # ownership default with no wiring.
    #
    # Company records answer by permission key instead: the caller needs
    # standing over the company and a key from their company roles
    # (`permitted?`, docs/plans/6.2-company-member-roles.md). A new company
    # permission is a catalog registration and a `permitted?` call, not a
    # subclass.
    #
    # This class is the storefront's extension seam: replace it via
    # `Spree::Dependencies.storefront_access_policy_class` when access must
    # widen or narrow beyond the owner and the keys — e.g. B2B company
    # governance where only an approver sees the subtree's purchases
    # (docs/plans/6.0-b2b-companies-and-catalogs.md). Override the entry
    # points and fall through to `super`:
    #
    #   class Enterprise::CompanyAccessPolicy < Spree::Storefront::AccessPolicy
    #     def scope(base, token: nil)
    #       return base.where(company_id: standing_company_ids) if
    #         base.klass <= Spree::Order && approver?
    #
    #       super
    #     end
    #   end
    #
    # Two things deliberately stay out of the policy: action vetoes (approval
    # required, spending limits) are checkout workflow `validate` hooks, and
    # the `/customers/me/*` endpoints stay owner-scoped by definition —
    # company-wide surfaces are their own endpoints built on this policy.
    class AccessPolicy
      # @return [Object, nil] the authenticated customer, or nil for guests
      attr_reader :user

      # @return [Spree::Store]
      attr_reader :store

      def initialize(user:, store:)
        @user = user
        @store = store
      end

      # Whether the caller may read a record: its owner by default; for carts
      # and orders, the owner (by JWT) or, while no customer holds it, the
      # bearer of the guest token.
      #
      # @param record [ActiveRecord::Base]
      # @param token [String, nil] the X-Spree-Token header value
      # @return [Boolean]
      def readable?(record, token: nil)
        return purchase_readable?(record, token: token) if purchase?(record)
        return permitted?(company_key(record, write: false), on: company_of(record)) if company_record?(record)

        owned?(record)
      end

      # Whether the caller may mutate a record. Same as +readable?+ by
      # default; carts and orders additionally refuse once completed.
      #
      # @param record [ActiveRecord::Base]
      # @param token [String, nil]
      # @return [Boolean]
      def writable?(record, token: nil)
        return purchase_writable?(record, token: token) if purchase?(record)
        return permitted?(company_key(record, write: true), on: company_of(record)) if company_record?(record)

        owned?(record)
      end

      # Whether a refused caller holds the guest token of a cart or order a
      # customer has adopted, without signing in. Most likely that customer
      # with a lapsed session, so the API asks them to sign in instead of
      # refusing ({Spree::Storefront::SignInRequired}).
      #
      # @param record [ActiveRecord::Base]
      # @param token [String, nil]
      # @return [Boolean]
      def sign_in_required?(record, token: nil)
        user.nil? && purchase?(record) && adopted?(record) && token_matches?(record, token)
      end

      # Narrows a relation to the records the caller may list: the caller's
      # own by default; for orders, the guest-token branch serves
      # order-confirmation lookups.
      #
      # @param base [ActiveRecord::Relation] pre-scoped by the controller
      #   (store, completeness, channel — every axis but ownership)
      # @param token [String, nil]
      # @return [ActiveRecord::Relation]
      def scope(base, token: nil)
        return purchases_scope(base, token: token) if purchase_class?(base.klass)
        return company_scope(base) if base.klass <= Spree::Company

        owned_scope(base)
      end

      # Whether the caller holds a company permission key on a company: standing
      # over it first, then the key from one of their company roles there or
      # above.
      #
      # @param key [String] a `company` audience key, e.g. `write_company_members`
      # @param on [Spree::Company]
      # @return [Boolean]
      def permitted?(key, on:)
        company_standing?(on) && permission_keys(on: on).include?(key.to_s)
      end

      # The caller's keys on a company: the union of what their memberships on
      # it and on every company above it grant. Every company is answered from
      # two queries made once per policy.
      #
      # @param on [Spree::Company]
      # @return [Array<String>]
      def permission_keys(on:)
        return [] if user.blank? || on.nil?

        (@company_permission_keys ||= {})[on.id] ||= begin
          node_ids = []
          node_id = on.id
          while node_id && standing_parent_ids.key?(node_id) && node_ids.exclude?(node_id)
            node_ids << node_id
            node_id = standing_parent_ids[node_id]
          end
          company_memberships.values_at(*node_ids).flatten.compact.flat_map(&:granted_keys).uniq
        end
      end

      # Whether the caller may give a role on a company: one of that company's
      # roles, holding no key the caller lacks there.
      #
      # @param role [Spree::CompanyRole]
      # @param on [Spree::Company]
      # @return [Boolean]
      def grantable_role?(role, on:)
        role.company_id == on.id && holds_all?(role.granted_keys, on: on)
      end

      # The company's roles the caller may give.
      #
      # @param company [Spree::Company]
      # @return [ActiveRecord::Relation]
      def grantable_roles(company)
        company.roles.where(id: company.roles.select { |role| grantable_role?(role, on: company) }.map(&:id))
      end

      # Whether the caller may give a member another role: they manage the
      # company's members, hold every key the member's role holds, and may
      # give the new one.
      #
      # @param membership [Spree::CompanyMembership]
      # @param role [Spree::CompanyRole]
      # @return [Boolean]
      def can_change_member?(membership, to:)
        manageable_member?(membership) && grantable_role?(to, on: membership.company)
      end

      # Whether the caller may remove a member: anyone may leave, and a member
      # manager may remove a member holding no key they lack.
      #
      # @param membership [Spree::CompanyMembership]
      # @return [Boolean]
      def can_remove_member?(membership)
        owned?(membership) || manageable_member?(membership)
      end

      # The orders of a company the caller may list: everyone's with
      # `read_company_orders`, their own otherwise.
      #
      # @param company [Spree::Company]
      # @param base [ActiveRecord::Relation] the company's orders
      # @return [ActiveRecord::Relation]
      def company_orders_scope(company, base)
        return base if permitted?(Spree::Company::READ_ORDERS_KEY, on: company)
        return base.none if user.blank?

        base.where(customer_id: user.id)
      end

      # The documents on a company's order the caller may read there. What a
      # buyer uploaded themselves is theirs alone: `read_company_orders` shows
      # a colleague the order, not the buyer's own paperwork.
      #
      # @param order [Spree::Order] one the caller may read
      # @param base [ActiveRecord::Relation] the order's customer-visible documents
      # @return [ActiveRecord::Relation]
      def company_order_documents_scope(order, base)
        owned?(order) ? base : base.where(uploaded_by_customer: false)
      end

      protected

      # --- carts and orders: token semantics ---

      def purchase_readable?(purchase, token:)
        purchase_owner?(purchase) || purchase_token_match?(purchase, token)
      end

      def purchase_writable?(purchase, token:)
        !purchase.completed? && purchase_readable?(purchase, token: token)
      end

      def purchases_scope(base, token:)
        if user.present?
          base.where(customer: user)
        elsif token.present?
          guest_token_scope(base, token)
        else
          base.none
        end
      end

      def purchase_owner?(purchase)
        user.present? && purchase.customer == user
      end

      def purchase_token_match?(purchase, token)
        !adopted?(purchase) && token_matches?(purchase, token)
      end

      # Whether a customer held the purchase while it was still a cart. Once a
      # customer adopts a cart, whoever started it keeps the token, and the
      # cart and the order it becomes are the customer's alone. A customer
      # linked only after placement, such as a guest who signed up at
      # checkout, leaves the token working for the guest who placed it.
      # Read from the columns: a deleted customer, or one staff detached from
      # the order, must not reopen it.
      def adopted?(purchase)
        cart = source_cart(purchase)
        cart ? cart.customer_id.present? : purchase.customer_id.present?
      end

      def source_cart(purchase)
        case purchase
        when Spree::Cart then purchase
        when Spree::OrderGroup then purchase.cart
        else purchase.cart || purchase.order_group&.cart
        end
      end

      # {#adopted?} as a query, for listing by token.
      def guest_token_scope(base, token)
        tokened = base.where(token: token)
        return tokened.where(customer_id: nil) if base.klass <= Spree::Cart

        guest_carts = Spree::Cart.where(customer_id: nil).select(:id)
        from_guest_cart = tokened.where(cart_id: guest_carts)
        return from_guest_cart.or(tokened.where(cart_id: nil, customer_id: nil)) if base.klass <= Spree::OrderGroup

        cartless_groups = Spree::OrderGroup.where(cart_id: nil).select(:id)
        from_guest_cart.
          or(tokened.where(cart_id: nil, order_group_id: Spree::OrderGroup.where(cart_id: guest_carts).select(:id))).
          or(tokened.where(cart_id: nil, customer_id: nil, order_group_id: nil)).
          or(tokened.where(cart_id: nil, customer_id: nil, order_group_id: cartless_groups))
      end

      def token_matches?(purchase, token)
        purchase.token.present? && token.present? && ActiveSupport::SecurityUtils.secure_compare(token, purchase.token)
      end

      # An order group is a purchase for access purposes: it carries the same
      # customer and guest token, and a guest who split their basket across
      # sellers has to be able to see what they bought.
      def purchase?(record)
        record.is_a?(Spree::Cart) || record.is_a?(Spree::Order) || record.is_a?(Spree::OrderGroup)
      end

      def purchase_class?(klass)
        klass <= Spree::Cart || klass <= Spree::Order || klass <= Spree::OrderGroup
      end

      # --- the company directory: standing ---

      # Standing over the record's company — a membership on it or a company
      # above it — is the first condition of every company answer, and the
      # place a subclass narrows who may act for a company at all.
      def company_record?(record)
        record.is_a?(Spree::Company) ||
          record.is_a?(Spree::CompanyMembership) || record.is_a?(Spree::CompanyInvitation)
      end

      def company_standing?(record)
        return false if user.blank? || record.nil?

        standing_parent_ids.key?(company_of(record).id)
      end

      def company_of(record)
        record.is_a?(Spree::Company) ? record : record.company
      end

      # The profile key for a company, the members key for its memberships and
      # invitations.
      def company_key(record, write:)
        scope = record.is_a?(Spree::Company) ? 'company_profile' : 'company_members'
        "#{write ? 'write' : 'read'}_#{scope}"
      end

      # id => parent_id of every company in the store the caller has standing over.
      def standing_parent_ids
        @standing_parent_ids ||= user.company_standing(store: store).pluck(:id, :parent_id).to_h
      end

      # company_id => the caller's memberships on it, with their roles.
      def company_memberships
        @company_memberships ||= user.company_memberships.
                                 where(company_id: standing_parent_ids.keys).
                                 includes(:role).
                                 group_by(&:company_id)
      end

      def manageable_member?(membership)
        permitted?(Spree::Company::MANAGE_MEMBERS_KEY, on: membership.company) &&
          holds_all?(membership.granted_keys, on: membership.company)
      end

      def holds_all?(keys, on:)
        (keys - permission_keys(on: on)).empty?
      end

      # The nodes the caller may list: their standing within the store.
      def company_scope(base)
        return base.none if user.blank?

        base.merge(user.company_standing(store: store))
      end

      # --- everything else: ownership ---

      # Ownership keys on `customer_id`, the canonical column since the
      # user_id -> customer_id rename (a record with no such column is owned by
      # no one, so the check fails closed). Deliberately not the deprecated
      # `user_id` alias, which disappears with the shim in 6.1.
      #
      # A model whose owner is polymorphic (Address, whose row may belong to a
      # customer, a company or a seller) answers `customer_id` for its own
      # customer rows only, so a business-owned row is owned by no customer and
      # the check fails closed there too.
      def owned?(record)
        user.present? && record.respond_to?(:customer_id) && record.customer_id == user.id
      end

      def owned_scope(base)
        return base.none if user.blank?

        if base.klass.column_names.include?('owner_id')
          base.where(owner_type: Spree.customer_class.to_s, owner_id: user.id)
        else
          base.where(customer_id: user.id)
        end
      end
    end
  end
end
