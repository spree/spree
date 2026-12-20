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

    def role_must_belong_to_company
      return if role.nil? || role.company_id == company_id

      errors.add(:role, :invalid, message: I18n.t('spree.company_role_not_in_company'))
    end
  end
end
