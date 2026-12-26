module Spree
  module Companies
    # Whether a company may act commercially — see catalogs, be priced by
    # its agreements, be bought for. The single answer every company-resolving
    # read consults: catalog resolution, sole-standing resolution, cart
    # +company_id+ writes and the +company_required+ storefront posture
    # (docs/plans/6.2-b2b-company-self-registration.md).
    #
    # The default activates every company, so registration is instant and the
    # +company_required+ posture reads "company members only". A store that
    # vets businesses first replaces this class via
    # `Spree::Dependencies.company_activation_policy_class`; subtree
    # semantics are the replacement's job, which is why {#active?} takes the
    # node — and a policy suspending a parent MUST answer inactive for every
    # node below it too, or a member's standing over a still-"active"
    # division keeps showing prices the suspended tree may not see.
    #
    # Self-service standing (company pages, members, invitations, the
    # address book) never consults this policy — members of an inactive
    # company keep their workspace while they wait.
    class ActivationPolicy
      # Built-in +pricing_access+ codes; a replacement policy may add its own.
      PRICING_ACCESS_CODES = %w[login_required company_required].freeze

      # Whether the company may act commercially.
      #
      # @param _company [Spree::Company]
      # @return [Boolean]
      def active?(_company)
        true
      end

      # The +pricing_access+ reason code for a viewer a +company_required+
      # channel withholds prices from, or nil when prices are visible. Prices
      # are for buyers: a member whose role may not buy for the company
      # (+write_company_carts+) is a viewer without one.
      #
      # @param user [Object, nil] the authenticated customer, nil for guests
      # @param store [Spree::Store, nil]
      # @return [String, nil] +login_required+ | +company_required+ | a
      #   policy-supplied code | nil
      def pricing_access_code(user:, store:)
        return 'login_required' if user.blank?

        # The membership nodes are enough: a conforming policy suspending a
        # parent answers inactive for everything below it, so expanding to
        # the divisions could not change the answer.
        companies = Spree::Company.purchasable_for(store: store, customer: user)
        companies.any? { |company| active?(company) } ? nil : 'company_required'
      end
    end
  end
end
