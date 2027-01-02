module Spree
  # A record that holds one of its company's roles — a membership, or the
  # invitation that becomes one. Buyer unless another is given.
  module CompanyRoleHolder
    extend ActiveSupport::Concern

    included do
      validate :role_must_belong_to_company, if: -> { will_save_change_to_role_id? || will_save_change_to_company_id? }
      before_validation(on: :create) { self.role ||= company&.buyer_role }
    end

    private

    # Reads a stored role with a lock, the one its deletion takes, so a role
    # deleted since it was loaded is refused and one given here is kept.
    def role_must_belong_to_company
      return if role.nil?

      role_company_id = role.new_record? ? role.company_id : Spree::CompanyRole.lock.where(id: role_id).pick(:company_id)
      return if role_company_id.present? && role_company_id == company_id

      errors.add(:role, :invalid, message: I18n.t('spree.company_role_not_in_company'))
    end
  end
end
