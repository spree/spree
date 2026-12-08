module Spree
  module SingleStoreResource
    extend ActiveSupport::Concern

    included do
      belongs_to :store, class_name: 'Spree::Store'

      before_validation :ensure_store, unless: :store_id?
      validate :ensure_store_association_is_not_changed
      validate :customer_must_belong_to_store, if: :customer_store_check?

      scope :for_store, ->(store) { where(store_id: store.id) }
    end

    protected

    def ensure_store
      self.store ||= Spree::Current.store
    end

    # A row saved before its model had a store (the window before an upgrade
    # step fills the column) may take one; a store once set never changes.
    def ensure_store_association_is_not_changed
      return unless store_id_changed? && persisted? && store_id_was.present?

      errors.add(:store, :store_association_can_not_be_changed, message: I18n.t('spree.errors.messages.store_association_can_not_be_changed'))
    end

    private

    # Customers belong to a store, so a record of one store never points at
    # another store's customer — a `customer_id` is resolved without a store
    # when it is assigned (docs/plans/6.1-store-owned-customers.md). A
    # customer not yet given a store by the upgrade step is let through.
    def customer_must_belong_to_store
      customer_store_id = customer&.try(:store_id)
      return if customer_store_id.nil? || store_id.nil? || customer_store_id == store_id

      errors.add(:customer, :invalid)
    end

    def customer_store_check?
      reflection = self.class.reflect_on_association(:customer)
      return false if reflection.nil? || reflection.polymorphic?

      will_save_change_to_attribute?(reflection.foreign_key) || will_save_change_to_store_id?
    end
  end
end
