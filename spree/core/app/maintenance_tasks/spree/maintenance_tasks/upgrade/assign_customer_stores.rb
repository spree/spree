module Spree
  module MaintenanceTasks
    module Upgrade
      # Customers belong to a store from Spree 6.2, and a customer with no
      # store cannot sign in or be found
      # (docs/plans/6.2-store-owned-customers.md). This gives every existing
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
          return tally(:skipped_email_taken) if email_taken?(customer)
          return tally(:skipped_identity_taken) if identity_taken?(customer, store_id)
          return tally(:would_assign) if dry_run?

          assigned = customer.transaction do
            # Saved since the walk read it, and given a store on that save.
            next false if customers.where(id: customer.id, store_id: nil).update_all(store_id: store_id, updated_at: Time.current).zero?

            Spree::UserIdentity.where(user_type: customer.class.name, user_id: customer.id, store_id: nil).update_all(store_id: store_id)
            ActsAsTaggableOn::Tagging.where(taggable_type: customer.class.polymorphic_name, taggable_id: customer.id, tenant: nil).
              update_all(tenant: store_id.to_s)
            true
          end
          tally(assigned ? :assigned : :skipped_already_assigned)
        end

        private

        def customers
          Spree.customer_class.unscoped
        end

        # A deleted store's orders are passed over: a customer given that store
        # could sign in nowhere.
        def store_id_for(customer)
          Spree::Order.unscoped.where(customer_id: customer.id, store_id: Spree::Store.select(:id)).
            order(created_at: :desc, id: :desc).pick(:store_id) || default_store_id
        end

        def default_store_id
          return @default_store_id if defined?(@default_store_id)

          @default_store_id = Spree::Store.where(default: true).pick(:id) || Spree::Store.order(:id).pick(:id)
        end

        # An email, in any casing, that a store-less customer shares with
        # another customer. Spree::Customer refuses such an email on every
        # save, so each one was written around validations or predates them:
        # every store-less holder is skipped for the merchant to settle.
        def email_taken?(customer)
          shared_emails.include?(customer.email.to_s.downcase)
        end

        # One grouped pass over the table, not a lookup per customer, since
        # no index covers the lowercased email.
        def shared_emails
          @shared_emails ||= begin
            lowered = customers.arel_table[:email].lower
            customers.group(lowered).having(Arel.sql('COUNT(*) > 1 AND COUNT(*) > COUNT(store_id)')).pluck(lowered).to_set
          end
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
