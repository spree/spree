module Spree
  module Companies
    # Whether a company may act commercially — see catalogs, be priced by
    # its agreements, be bought for. The single answer every company-resolving
    # read consults: catalog resolution, sole-standing resolution, cart
    # +company_id+ writes and the +company_required+ storefront posture
    # (docs/plans/6.2-b2b-company-self-registration.md).
    #
    # A company may act when it and every company above it is active and none
    # of them waits for its registrant to confirm their email, so suspending a
    # parent stops its divisions too. A store with its own rules
    # replaces this class via
    # `Spree::Dependencies.company_activation_policy_class`; the replacement
    # must keep that subtree rule, or a member's standing over a still-"active"
    # division keeps showing prices the suspended tree may not see.
    #
    # Self-service standing (company pages, members, invitations, the
    # address book) never consults this policy — members of an inactive
    # company keep their workspace while they wait.
    class ActivationPolicy
      # Built-in +pricing_access+ codes; a replacement policy may add its own.
      PRICING_ACCESS_CODES = %w[login_required company_required email_confirmation_required approval_pending].freeze

      # Whether the company may act commercially.
      #
      # @param company [Spree::Company]
      # @return [Boolean]
      def active?(company)
        company.self_and_ancestors.all? { |node| node.active? && !node.awaiting_email_confirmation? }
      end

      # The +pricing_access+ reason code for a viewer a +company_required+
      # channel withholds prices from, or nil when prices are visible. Prices
      # are for buyers: a member whose role may not buy for the company
      # (+write_company_carts+) is a viewer without one.
      #
      # @param user [Object, nil] the authenticated customer, nil for guests
      # @param store [Spree::Store, nil]
      # @return [String, nil] +login_required+ | +company_required+ |
      #   +email_confirmation_required+ when confirming their own email is the
      #   viewer's next step | +approval_pending+ when a company they may buy
      #   for waits for someone else | a policy-supplied code | nil
      def pricing_access_code(user:, store:)
        return 'login_required' if user.blank?

        # The membership nodes are enough: a conforming policy suspending a
        # parent answers inactive for everything below it, so expanding to
        # the divisions could not change the answer.
        companies = Spree::Company.purchasable_for(store: store, customer: user)
        return if companies.any? { |company| active?(company) }

        chains = companies.map(&:self_and_ancestors)
        unconfirmed = nodes_awaiting_email_confirmation(chains)
        return 'email_confirmation_required' if unconfirmed.any? { |node| node.registered_by_id == user.id }

        waiting = unconfirmed.any? || chains.any? { |chain| chain.any?(&:pending?) }
        waiting ? 'approval_pending' : 'company_required'
      end

      private

      # Left out where a node was denied, suspended or closed: confirming an
      # email would not bring that company back.
      def nodes_awaiting_email_confirmation(chains)
        chains.select { |chain| chain.all? { |node| node.active? || node.pending? } }.
          flatten.select(&:awaiting_email_confirmation?)
      end
    end
  end
end
