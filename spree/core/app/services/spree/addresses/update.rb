module Spree
  module Addresses
    class Update
      prepend Spree::ServiceModule::Base
      include Spree::Addresses::Helper

      def call(address:, address_params:, **opts)
        ApplicationRecord.transaction do
          perform(address: address, address_params: address_params, **opts)
        end
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed => e
        failure(e.record)
      end

      private

      def perform(address:, address_params:, **opts)
        # nil, not false: saying nothing about a flag leaves the owner's slot
        # where it is, while false is a request to give it up.
        default_billing = address_params.key?(:is_default_billing) ? address_params.delete(:is_default_billing) : opts.fetch(:default_billing, nil)
        default_shipping = address_params.key?(:is_default_shipping) ? address_params.delete(:is_default_shipping) : opts.fetch(:default_shipping, nil)
        address_changes_except = opts.fetch(:address_changes_except, [])

        prepare_address_params!(address, address_params)
        address.assign_attributes(address_params)

        address_changes = address.changes.except(*address_changes_except)

        # Ignore changes that are only different in case as encrypted fields are processed by rails as downcased
        address_changes.reject! do |attr, (old_val, new_val)|
          old_val.to_s.casecmp?(new_val.to_s)
        end

        address_changed = address_changes.any?
        if !address_changed && defaults_changed?(address, default_billing, default_shipping)
          assign_owner_default(
            owner: address.owner,
            address_id: address.id,
            default_billing: default_billing,
            default_shipping: default_shipping
          )
        end

        return success(address) unless address_changed

        if address.editable?
          address.update!(address_params)

          assign_owner_default(
            owner: address.owner,
            address_id: address.id,
            default_billing: default_billing,
            default_shipping: default_shipping
          )

          reassign_incomplete_orders(address.id, address)

          success(address)
        elsif new_address(address_params).valid?
          old_address_id = address.id
          address.lock_row

          if new_address.owner.present?
            # A replacement inherits whatever the row it replaces was default
            # for, so the owner keeps prefilling with the same site — unless
            # the request gives that slot up, which the old row still holds.
            #
            # Read and released before the destroy: destroying hands the old
            # row's slots to whichever entry is newest, which need not be the
            # replacement (a duplicate found in the book can be older).
            #
            # The owner stays locked until the replacement takes the slots,
            # so a promotion of another entry landing in between waits for
            # this request instead of being overwritten by it.
            address.owner.reload(lock: true)
            default_billing = true if default_billing.nil? && address.is_default_billing?
            default_shipping = true if default_shipping.nil? && address.is_default_shipping?

            assign_owner_default(
              owner: new_address.owner,
              address_id: old_address_id,
              default_billing: (false if default_billing == false),
              default_shipping: (false if default_shipping == false)
            )
          end

          address.destroy!

          if new_address.owner.present?
            assign_owner_default(
              owner: new_address.owner,
              address_id: new_address.id,
              default_billing: default_billing,
              default_shipping: default_shipping
            )
          end

          reassign_incomplete_orders(old_address_id, new_address)

          success(new_address)
        else
          failure(new_address)
        end
      end

      # An update that names no country keeps the one already on the address —
      # the edit forms post a partial set of fields.
      def prepare_address_params!(address, address_params)
        address_params[:owner_type] = address&.owner_type
        address_params[:owner_id] = address&.owner_id
        address_params[:country_code] ||= address.country_code
        address_params.transform_values!(&:presence)
      end

      # Keyed on the customer who started the order — which for a guest is no
      # customer at all, so a guest's carts are matched by the same nil. A
      # company book's entries are skipped: an order belongs to the person who
      # placed it, never to the organization's address book.
      def reassign_incomplete_orders(old_address_id, new_address)
        return if new_address.business_owned?

        orders = Spree::Order.incomplete.where(customer_id: new_address.owner_id)
        orders.where(ship_address_id: old_address_id).update_all(ship_address_id: new_address.id, updated_at: Time.current)
        orders.where(bill_address_id: old_address_id).update_all(bill_address_id: new_address.id, updated_at: Time.current)
      end

      # Whether this edit only moves the owner's default pointers, leaving the
      # address itself untouched — asked of whichever owner keeps the book.
      #
      # A flag of false is a request in its own right ("stop defaulting to
      # this one"), so what matters is whether the slot would end up somewhere
      # different, not whether the flag is truthy.
      def defaults_changed?(address, default_billing, default_shipping)
        owner = address.owner
        return false unless owner.respond_to?(:default_address_id)

        default_moves?(owner, :bill, default_billing, address) ||
          default_moves?(owner, :ship, default_shipping, address)
      end

      def default_moves?(owner, kind, flag, address)
        held = owner.default_address_id(kind) == address.id

        flag ? !held : (flag == false && held)
      end

      def new_address(address_params = {})
        @new_address ||= ::Spree::Address.find_duplicate(address_params) ||
                         ::Spree::Address.create(
                           Spree::Address.resolve_geo_params(address_params.except(:id, :updated_at, :created_at))
                         )
      end
    end
  end
end
