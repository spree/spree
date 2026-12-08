FactoryBot.define do
  factory :order, class: Spree::Order do
    # Declared so a customer created here joins the order's store; a nil
    # store is filled in before create, as it always was.
    store { nil }
    customer { store ? association(:customer, store: store) : association(:customer) }
    bill_address
    completed_at { nil }
    email        { customer&.email }
    currency     { 'USD' }
    locale       { 'en' }

    transient do
      line_items_price { BigDecimal(10) }
      attach_to_default_store { true }
      # Legacy machine vocabulary shim — the state column is gone. 'complete'
      # marks the order completed; every other value is ignored (mid-checkout
      # entities are carts since 6.0).
      state { nil }
    end

    after(:create) do |order, evaluator|
      if evaluator.state.to_s == 'complete' && order.completed_at.blank?
        order.update_columns(completed_at: Time.current, status: 'placed')
      elsif evaluator.state.to_s == 'canceled'
        order.update_columns(status: 'canceled', canceled_at: order.canceled_at || Time.current)
      end
    end

    before(:create) do |order|
      unless order.store.present?
        store = begin
          default = Spree::Store.default
          default&.persisted? ? default : nil
        end
        order.store = store || create(:store)
      end
    end

    factory :order_with_totals do
      after(:create) do |order, evaluator|
        create(:line_item, order: order, price: evaluator.line_items_price)
        order.line_items.reload # to ensure order.line_items is accessible after

        order.update_column(:total_quantity, order.line_items.count)
        order.reload
      end
    end

    factory :order_with_line_item_quantity do
      transient do
        line_items_quantity { 1 }
      end

      after(:create) do |order, evaluator|
        create(:line_item, order: order, price: evaluator.line_items_price, quantity: evaluator.line_items_quantity)
        order.line_items.reload # to ensure order.line_items is accessible after
      end
    end

    factory :order_with_line_items do
      ship_address

      transient do
        line_items_count       { 1 }
        without_line_items     { false }
        shipment_cost          { 100 }
        shipping_method_filter { Spree::DeliveryMethod::STOREFRONT }
        variants               { [] }
      end

      after(:create) do |order, evaluator|
        if evaluator.variants.empty? && !evaluator.without_line_items
          create_list(:line_item, evaluator.line_items_count, order: order, price: evaluator.line_items_price)
          order.line_items.reload
        end

        if evaluator.variants.any?
          evaluator.variants.each { |variant| create(:line_item, order: order, product: variant.product, variant: variant, price: evaluator.line_items_price) }
          order.line_items.reload
        end

        stock_location = order.line_items&.first&.variant&.stock_levels&.first&.stock_location || create(:stock_location)
        create(:fulfillment, order: order, cost: evaluator.shipment_cost, stock_location: stock_location)
        order.fulfillments.reload

        order.recalculate_totals!
      end

      factory :completed_order_with_totals do
        after(:create) do |order, evaluator|
          # Set completed_at before refreshing shipment rates so order.completed? returns true
          # This prevents the shipping rate selection from recalculating order totals
          order.update_columns(completed_at: order.completed_at || Time.current, status: 'placed')
          order.refresh_delivery_rates(evaluator.shipping_method_filter)
        end

        factory :completed_order_with_pending_payment do
          after(:create) do |order|
            create(:payment, amount: order.total, order: order)
          end
        end

        factory :completed_order_with_store_credit_payment do
          after(:create) do |order|
            store_credit = create(:store_credit, amount: order.total, store: order.store, customer: order.customer)
            payment_method = create(:store_credit_payment_method, store: order.store)

            create(:store_credit_payment, amount: order.total, order: order, source: store_credit, payment_method: payment_method)
          end
        end

        factory :order_ready_to_ship do
          payment_state  { 'paid' }
          shipment_state { 'unfulfilled' }

          transient do
            with_payment { true }
          end

          after(:create) do |order, evaluator|
            if evaluator.with_payment
              create(:payment, amount: order.total, order: order, status: 'completed')
              # payment_state above claims the order is paid; payment_total is
              # what the code actually reads (Fulfillments::Fulfill refuses an
              # unpaid order). The order learns this from payment events in
              # real life, and those are disabled in the test environment, so
              # the factory states it directly rather than leaving the two
              # halves disagreeing.
              order.update_column(:payment_total, order.payments.completed.sum(:amount))
            end

            order.fulfillments.each do |shipment|
              shipment.fulfillment_items.update_all status: 'on_hand'
              shipment.update_column(:status, 'unfulfilled')
            end
            order.reload
          end

          factory :shipped_order do
            shipment_state { 'fulfilled' }

            after(:create) do |order|
              order.fulfillments.each do |shipment|
                shipment.fulfillment_items.update_all status: 'shipped'
                shipment.update_columns(
                  status: 'fulfilled',
                  tracking: '1234567890'
                )
              end
            end
          end
        end
      end
    end
  end
end
