module Spree
  module MaintenanceTasks
    module Upgrade
      # Customers belong to a store from Spree 6.1, and a customer with no
      # store cannot sign in or be found
      # (docs/plans/6.1-store-owned-customers.md). This gives every existing
      # customer the store of their latest order, or the default store when
      # they have none, and stamps that store on their OAuth identities and
      # tags.
      #
      # A customer whose email or social account that store already holds (an
      # account opened there after the upgrade was deployed) is left without a
      # store and counted, never merged: which account to keep is the
      # merchant's call.
      #
      # Walks the customers still without a store, so a run that stops is
      # started again and carries on with what is left.
      class AssignCustomerStores < Spree::MaintenanceTask
        supports_dry_run
        collection_batch_size 1_000

        def collection
          customers.where(store_id: nil).order(:id)
        end

        def process(customer)
          store_id = store_id_for(customer)
          return tally(:skipped_without_store) if store_id.nil?
          return tally(:skipped_email_taken) if email_taken?(customer, store_id)
          return tally(:skipped_identity_taken) if identity_taken?(customer, store_id)
          return tally(:would_assign) if dry_run?

          customer.transaction do
            customers.where(id: customer.id, store_id: nil).update_all(store_id: store_id, updated_at: Time.current)
            Spree::UserIdentity.where(user_type: customer.class.name, user_id: customer.id, store_id: nil).update_all(store_id: store_id)
            ActsAsTaggableOn::Tagging.where(taggable_type: customer.class.polymorphic_name, taggable_id: customer.id, tenant: nil).
              update_all(tenant: store_id.to_s)
          end
          tally(:assigned)
        end

        private

        def customers
          Spree.customer_class.unscoped
        end

        def store_id_for(customer)
          Spree::Order.unscoped.where(customer_id: customer.id).order(created_at: :desc, id: :desc).pick(:store_id) ||
            default_store_id
        end

        def default_store_id
          return @default_store_id if defined?(@default_store_id)

          @default_store_id = Spree::Store.where(default: true).pick(:id) || Spree::Store.order(:id).pick(:id)
        end

        # Exact matches through the (store_id, email) index, so the walk stays
        # linear: a customer with a store can never hold another casing of a
        # store-less customer's email, which Spree::Customer refuses.
        def email_taken?(customer, store_id)
          customers.exists?(store_id: store_id, email: [customer.email, customer.email.to_s.downcase].uniq)
        end

        def identity_taken?(customer, store_id)
          identities = Spree::UserIdentity.where(user_type: customer.class.name, user_id: customer.id, store_id: nil)

          identities.pluck(:provider, :uid).any? do |provider, uid|
            Spree::UserIdentity.exists?(provider: provider, uid: uid, user_type: customer.class.name, store_id: store_id)
          end
        end
      end
    end
  end
end
