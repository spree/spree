module Spree
  class Promotion
    module Rules
      class FirstOrder < Spree::PromotionRule
        attr_reader :user, :email, :store

        def eligible?(order, options = {})
          @order = order
          @user = order.try(:customer) || options[:user]
          @email = if options[:email].present?
                     order.email = options[:email]
                     order.email
                   elsif order.email.present?
                     order.email
                   end
          @store = order.store

          if user || email
            if !completed_orders.blank? && completed_orders.first != order
              eligibility_errors.add(:base, eligibility_error_message(:not_first_order))
            end
          else
            eligibility_errors.add(:base, eligibility_error_message(:no_user_or_email_specified))
          end

          eligibility_errors.empty?
        end

        private

        # A cart also counts checkouts still being completed, so two carts
        # completed at once cannot both be the first order.
        def completed_orders
          orders = user ? store.orders.where(customer: user) : store.orders.where(email: email)
          @order.is_a?(Spree::Cart) ? orders.placed_or_checking_out : orders.complete
        end
      end
    end
  end
end
