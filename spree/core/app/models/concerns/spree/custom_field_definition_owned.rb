module Spree
  # A record that belongs to a store through its custom field definition: a
  # field's value, and a choice of a choice field. Neither has a `store_id`,
  # and the store has no association for `Spree::Base.for_store` to follow.
  module CustomFieldDefinitionOwned
    extend ActiveSupport::Concern

    included do
      scope :for_store, lambda { |store|
        joins(:custom_field_definition).where(Spree::CustomFieldDefinition.table_name => { store_id: store.id })
      }
    end

    def translatable_store
      custom_field_definition&.translatable_store || super
    end
  end
end
