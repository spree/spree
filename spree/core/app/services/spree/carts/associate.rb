module Spree
  module Carts
    class Associate
      prepend Spree::ServiceModule::Base

      def call(guest_cart: nil, guest_order: nil, customer: nil, user: nil, override_email: true, guest_only: false, assign_default_addresses: true)
        if guest_order
          Spree::Deprecation.warn(
            'Calling Spree::Carts::Associate with guest_order: is deprecated and will be removed in Spree 6.3. Pass guest_cart: instead.'
          )
          guest_cart ||= guest_order
        end
        if user && customer.nil?
          Spree::Deprecation.warn(
            'Calling Spree::Carts::Associate with user: is deprecated and will be removed in Spree 6.3. Pass customer: instead.'
          )
          customer = user
        end
        return failure(guest_cart, 'Already assigned to a customer') if guest_only && guest_cart.customer.present? && guest_cart.customer != customer

        guest_cart.customer       = customer
        guest_cart.email          = customer.email if override_email
        # Only valid saved defaults are copied — update_all below skips
        # validations, so a broken address-book entry must not land on the
        # cart. Digital-only checkouts never receive a ship address.
        if assign_default_addresses
          guest_cart.bill_address ||= customer.bill_address if customer.bill_address&.valid?
          guest_cart.ship_address ||= customer.ship_address if default_ship_address_usable?(guest_cart, customer.ship_address)
        end

        changes = {
          customer_id: guest_cart.customer&.id,
          email: guest_cart.email,
          bill_address_id: guest_cart.bill_address&.id,
          ship_address_id: guest_cart.ship_address&.id
        }.compact

        # immediately persist the changes we just made, but don't use save
        # since we might have an invalid address associated
        # Keyed on the token the cart was loaded with: a cart whose token was
        # replaced since, handed to another buyer, is not taken over.
        written = ActiveRecord::Base.connected_to(role: :writing) do
          guest_cart.class.unscoped.where(id: guest_cart.id, token: guest_cart.token).update_all(changes)
        end
        return failure(guest_cart, I18n.t('spree.cart_token_replaced')) if written.zero?

        # Manually publish the update event since update_all bypasses
        # callbacks — under the record's own prefix (cart.updated for carts).
        guest_cart.publish_event("#{guest_cart.event_prefix}.updated") if changes.present?

        success(guest_cart)
      end

      private

      def default_ship_address_usable?(guest_cart, address)
        address&.valid? && guest_cart.delivery_step_required? && guest_cart.market_serves_address?(address)
      end
    end
  end
end
