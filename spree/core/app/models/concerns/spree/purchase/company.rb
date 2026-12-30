module Spree
  module Purchase
    # Which company node a sale is for, shared by Spree::Cart and
    # Spree::Order. The purchase points at any node in the tree — buying *for*
    # a division is pointing at it — and tax reads through the node's legal
    # entity, never the node itself
    # (docs/plans/6.0-b2b-companies-and-catalogs.md).
    module Company
      extend ActiveSupport::Concern

      included do
        belongs_to :company, class_name: 'Spree::Company', optional: true

        # Guarded on the model rather than in the controller so every path is
        # covered — the admin write, the storefront one, and the console.
        # Companies are store-scoped, so a node from another store would tax
        # this sale against a business the merchant does not trade as.
        validate :company_belongs_to_store, if: :company_id_changing?
        # The storefront's write path is the cart; an order's company arrives
        # from completion (already validated on the cart) or from staff, whose
        # authority is the admin credential rather than a membership. A guest
        # cart has no standing at all, so naming a company on one is refused
        # outright — company ids are not secrets, and a token-authorized cart
        # must not be able to claim another business's tax exemptions and
        # catalog prices.
        validate :customer_has_standing_over_company,
                 if: -> { is_a?(Spree::Cart) && company_id_changing? }
      end

      # @return [Boolean] whether this sale is for a business customer
      def b2b?
        resolved_company.present?
      end

      # The node this sale is for. An explicit choice wins; otherwise a buyer
      # whose standing in this store resolves to exactly one membership is
      # unambiguous and resolves to that membership's node.
      #
      # Only companies the buyer may buy for count (`write_company_carts`).
      # A buyer with several memberships resolves to nothing until the cart
      # says which node it is for — refusing to guess, because guessing would
      # invoice one business for another's purchase.
      #
      # @return [Spree::Company, nil]
      def resolved_company
        # A placed order answers from what it was stamped with, never by
        # resolving again — otherwise adding a buyer to a company months later
        # would reach back and exempt an order that legitimately charged tax.
        return company if is_a?(Spree::Order) && completed?
        return @held_company.first if @held_company
        return named_company if company_id.present?

        sole_standing_company
      end

      # Answers every company question in the block from one read, so a member
      # removed or given another role meanwhile cannot leave the sale's
      # requirements, tax and company describing different buyers.
      def holding_resolved_company
        @held_company = [resolved_company]
        yield
      ensure
        @held_company = nil
      end

      # The node the client named on this sale, for as long as the buyer may
      # still buy for it (`write_company_carts`, from their company role). That
      # is validated when a cart's node is written and nothing clears the
      # column when it ends, so a cart asks again rather than trusting it — otherwise a removed member keeps the
      # company's prices, tax registration and payment terms through a cart
      # they named it on. A cart whose node no longer stands resolves to no
      # company, and checkout refuses it until the buyer names another or
      # clears it: falling back to their remaining membership would invoice
      # one business for a purchase prepared for another. An order's authority
      # is staff or a completed cart, so it keeps what it was given.
      #
      # @return [Spree::Company, nil]
      def named_company
        return company if company.nil? || !is_a?(Spree::Cart)

        company if company.purchasable_by?(customer)
      end

      # @return [Boolean] whether this cart names a node its buyer can no longer act for
      def company_standing_lost?
        is_a?(Spree::Cart) && company_id.present? && resolved_company.nil?
      end

      # The tax anchor for this sale: the resolved node's nearest
      # self-or-ancestor legal entity. Registrations and exemption
      # certificates are always read through it — a division holds none, and
      # reading the node's own would silently lose the exemption.
      #
      # @return [Spree::Company, nil]
      def company_legal_entity
        resolved_company&.legal_entity
      end

      # Whether the sale's company may use its agreements on it: tax
      # exemptions and payment terms. A placed order is not asked again:
      # deactivating a company months later must not restate a sale that was
      # legitimate when placed (docs/plans/6.2-b2b-company-self-registration.md).
      #
      # @param node [Spree::Company, nil] the resolved company, when the caller already read it
      # @return [Boolean] false when the sale is for no company
      def company_active?(node = resolved_company)
        return false if node.nil?
        return true if is_a?(Spree::Order) && completed?

        Spree.company_activation_policy.active?(node)
      end

      # Whether a +company_required+ channel must refuse completion. The staff
      # exemption lives with the checkout requirement that consumes this.
      #
      # @return [Boolean]
      def company_activation_missing?
        return false if channel.blank? || !channel.storefront_company_required?

        !company_active?
      end

      # Why a signed-in buyer's sale is refused on a +company_required+
      # channel. Each remedy has its code: a buyer who may buy for an active
      # company (the same test that shows them prices) only has to say which
      # one the order is for, one who hasn't confirmed their email has to do
      # that, and everyone else has to register or join one, or wait for
      # activation. A guest's remedy is signing in, so they
      # get no code here.
      #
      # @return [String, nil] a checkout requirement code, nil when nothing is missing
      def company_requirement_code
        return if customer.nil? || !company_activation_missing?

        access_code = Spree.company_activation_policy.pricing_access_code(user: customer, store: store)
        case access_code
        when nil then 'company_selection_required'
        when 'email_confirmation_required' then access_code
        else 'company_activation_required'
        end
      end

      private

      def company_id_changing?
        new_record? ? company_id.present? : will_save_change_to_company_id?
      end

      def company_belongs_to_store
        return if company.nil? || store_id.nil?
        return if company.store_id == store_id

        errors.add(:company, :invalid)
      end

      def customer_has_standing_over_company
        return if company.nil?
        return errors.add(:company, :invalid) unless company.purchasable_by?(customer)
        # Distinct from :invalid so a storefront can tell "not yours" from
        # "not active".
        return if Spree.company_activation_policy.active?(company)

        errors.add(:company, :not_active)
      end

      # Deliberately not memoized. An instance variable survives #reload, so a
      # value cached before a membership was added stays stale for the life of
      # the object — which silently dropped the company at completion. Caching
      # this safely needs the reset-on-reload machinery; the repeated query is
      # the cheaper problem.
      def sole_standing_company
        return nil if store_id.nil?

        Spree::Company.sole_standing_for(store: store, customer: customer)
      end
    end
  end
end
