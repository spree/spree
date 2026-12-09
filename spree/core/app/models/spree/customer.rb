# Default storefront customer model.
#
# Ships in the gem with has_secure_password; apps needing extra columns add their
# own migrations against spree_customers or point Spree.customer_class at a custom
# model that includes Spree::CustomerMethods.
module Spree
  class Customer < Spree.base_class
    self.table_name = 'spree_customers'

    # `validations: false` — password presence is not enforced at the model level;
    # storefront registration owns that requirement, and admin-created customers
    # claim their account via password reset.
    has_secure_password validations: false

    include Spree::CustomerMethods
    include Spree::AccountLockout
    include Spree::PasswordPolicy

    validates :email, presence: true, uniqueness: { case_sensitive: false, scope: [:store_id, *spree_base_uniqueness_scope].uniq }
    # Until the upgrade step gives every customer a store, an email held by a
    # customer with none stays theirs in every store, so nobody can register
    # it first and lock them out. Removed in Spree 6.4, when the store is required.
    validate :email_not_held_by_customer_without_store, if: -> { store_id.present? && (will_save_change_to_email? || will_save_change_to_store_id?) }
    # Only on change, so existing accounts with a malformed email can still be saved.
    validates :email, email: true, length: { maximum: 254 }, allow_blank: true, if: :will_save_change_to_email?

    attribute :accepts_email_marketing, :boolean, default: false

    # Back-compat with callers and auth strategies that check +valid_password?+.
    # Guards a blank digest (password-less accounts) so it returns false instead
    # of raising BCrypt::Errors::InvalidHash on older Rails/bcrypt versions.
    # @param password [String]
    # @return [Boolean]
    def valid_password?(password)
      return false if password_digest.blank?

      authenticate(password).present?
    end

    private

    def email_not_held_by_customer_without_store
      return if email.blank?

      holders = self.class.unscoped.where(store_id: nil).where(self.class.arel_table[:email].lower.eq(email.downcase))
      holders = holders.where.not(id: id) if persisted?
      errors.add(:email, :taken) if holders.exists?
    end
  end
end
