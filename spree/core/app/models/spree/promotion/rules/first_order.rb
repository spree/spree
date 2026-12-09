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
            eligibility_errors.add(:base, eligibility_error_message(:not_first_order)) if earlier_orders.exists?
          else
            eligibility_errors.add(:base, eligibility_error_message(:no_user_or_email_specified))
          end

          eligibility_errors.empty?
        end

        private

        # The buyer's other orders, placed or still being checked out: two
        # checkouts completed at once, or a checkout and a staff draft, must
        # not both be the first. A split checkout's orders are one between them.
        def earlier_orders
          orders = user ? store.orders.where(customer: user) : store.orders.where(email: email)
          orders = orders.placed_or_checking_out
          @order.is_a?(Spree::Order) ? orders.where.not(id: @order.sibling_order_ids) : orders
        end
      end
    end
  end
end
