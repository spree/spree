module Spree
  module Api
    module V3
      module Admin
        module Customers
          # A customer's saved ways to pay other than cards (a PayPal or Klarna
          # account, say).
          class PaymentSourcesController < BaseController
            # Takes the source off the customer's saved payment methods rather
            # than deleting it, so past payments keep what they were paid with.
            def destroy
              @resource.remove_from_customer!
              head :no_content
            end

            protected

            def scope
              Spree::PaymentSource.where(customer: @parent, payment_method_id: current_store.payment_methods.select(:id))
            end

            def model_class
              Spree::PaymentSource
            end

            def serializer_class
              Spree.api.admin_payment_source_serializer
            end
          end
        end
      end
    end
  end
end
