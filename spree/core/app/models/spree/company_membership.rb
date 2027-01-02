module Spree
  # Joins a customer to a company node. Standing covers the node and
  # everything below it — any authorization question ("may this customer act
  # for node N") is a membership check on N's self-and-ancestors, never an
  # equality check on one node.
  #
  # Always active and always customer-backed: the not-yet-registered case is a
  # {Spree::CompanyInvitation}, never a nullable customer or a status here.
  #
  # Every membership holds one of its own company's roles, Buyer unless
  # another is given. What the role grants reaches the node and everything
  # below it (docs/plans/6.2-company-member-roles.md).
  class CompanyMembership < Spree.base_class
    has_prefix_id :cmem

    include Spree::CompanyRoleHolder

    publishes_lifecycle_events

    belongs_to :company, class_name: 'Spree::Company', inverse_of: :memberships
    belongs_to :customer, class_name: Spree.customer_class.to_s, inverse_of: :company_memberships
    belongs_to :role, class_name: 'Spree::CompanyRole', inverse_of: :memberships

    validates :customer_id, uniqueness: { scope: [:company_id, *spree_base_uniqueness_scope] }
    validate :customer_must_belong_to_company_store, if: -> { will_save_change_to_customer_id? || will_save_change_to_company_id? }
    delegate :store, :store_id, to: :company

    # @return [Array<String>] the keys this membership grants on its node and below
    def granted_keys
      role&.granted_keys || []
    end

    private

    # A customer not yet given a store by the upgrade step is let through.
    def customer_must_belong_to_company_store
      customer_store_id = customer&.try(:store_id)
      return if customer_store_id.nil? || company.nil? || customer_store_id == company.store_id

      errors.add(:customer, :invalid)
    end
  end
end
