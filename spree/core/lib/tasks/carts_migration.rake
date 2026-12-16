# frozen_string_literal: true

# 5.6 → 6.0: convert incomplete orders into Spree::Cart rows
# (docs/plans/6.0-cart-order-split.md, Wave 7 — the last flip).
#
# Every order that never completed and was never canceled becomes a cart with
# the same token/binding; its money and checkout records are re-owned
# (cart_id set, order_id nulled) and the hollow order row is deleted.
# Completed and canceled orders are untouched (their cart_id stays nil).
# Orders holding payment sessions convert last so an interrupted run leaves
# the riskiest rows for the retry. Idempotent — converted orders are gone.
#
# Once a 6.0 (or later) boundary is stamped, or this step has already
# succeeded as a maintenance task run (the dashboard runs steps one at a time
# and never stamps a boundary), the task does nothing: every legacy order was
# converted by then, and any incomplete order after it is a 6.0 draft order
# (admin-created, status 'draft'), which must stay an order. FORCE_CART_CONVERSION=1 converts
# anyway — including those drafts.
namespace :spree do
  desc 'Detach cart-phase fulfillment items from orders they never belonged to'
  # Early 6.0 builds wrote the cart's id into fulfillment_items.order_id during
  # checkout, silently linking the item to whichever order shared that id.
  # Cart-phase items carry no order — completion stamps the real one onto the
  # copied rows. Idempotent.
  task repair_cart_fulfillment_item_orders: :environment do
    count = Spree::FulfillmentItem.
            where.not(order_id: nil).
            where(fulfillment_id: Spree::Fulfillment.where.not(cart_id: nil).select(:id)).
            update_all(order_id: nil)
    puts "spree_fulfillment_items: #{count} cart-phase rows detached from orders"
  end

  desc 'Convert incomplete legacy orders into Spree::Cart rows'
  task migrate_incomplete_orders_to_carts: :environment do
    upgraded = Spree::UpgradeRecord.pluck(:version).any? { |version| Spree::Upgrade.compare(version, '6.0') >= 0 }
    upgraded ||= Spree::MaintenanceTaskRun.
                 where(task_name: 'Spree::MaintenanceTasks::UpgradeStep', status: 'succeeded', dry_run: false).
                 any? { |run| run.arguments.to_h['step_id'] == 'migrate_incomplete_orders_to_carts' }
    if upgraded && ENV['FORCE_CART_CONVERSION'] != '1'
      puts 'Spree 6.0 upgrade (or a successful run of this step) already recorded; skipping so 6.0 draft orders stay orders. ' \
           'Run with FORCE_CART_CONVERSION=1 to convert incomplete orders anyway (6.0 draft orders included).'
      next
    end

    batch_size = ENV.fetch('BATCH_SIZE', 250).to_i
    stats = Hash.new(0)

    # spree_state_changes has no model anymore (removed in 6.0; the table
    # survives until 6.3 as legacy data), so read it anonymously.
    state_changes = Class.new(ActiveRecord::Base) { self.table_name = 'spree_state_changes' }

    incomplete = Spree::Order.unscoped.where(completed_at: nil, canceled_at: nil)
    with_sessions_ids = incomplete.joins(:payment_sessions).distinct.ids
    plain_ids = incomplete.where.not(id: with_sessions_ids).ids

    puts "#{plain_ids.size} incomplete orders to convert (+#{with_sessions_ids.size} with payment sessions, converted last)"

    convert = lambda do |order|
      ActiveRecord::Base.transaction do
        cart = Spree::Cart.new(
          store_id: order.store_id,
          token: order.token,
          email: order.email,
          currency: order.currency,
          locale: order.locale,
          customer_id: order.user_id,
          market_id: order.market_id,
          channel_id: order.channel_id,
          ship_address_id: order.ship_address_id,
          bill_address_id: order.bill_address_id,
          accept_marketing: order.accept_marketing,
          customer_note: order.customer_note,
          last_ip_address: order.last_ip_address,
          gift_card_id: order.gift_card_id,
          metadata: order.metadata,
          item_total: order.item_total,
          total_quantity: order.total_quantity,
          adjustment_total: order.adjustment_total,
          included_tax_total: order.included_tax_total,
          additional_tax_total: order.additional_tax_total,
          taxable_adjustment_total: order.taxable_adjustment_total,
          non_taxable_adjustment_total: order.non_taxable_adjustment_total,
          discount_total: order.discount_total,
          fee_total: order.fee_total,
          delivery_total: order.delivery_total,
          payment_total: order.payment_total,
          total: order.total
        )
        cart.preferred_stock_location_id = order.preferred_stock_location_id if order.preferred_stock_location_id.present?
        # save!(validate: false) skips before_validation, so resolve the now
        # mandatory market/channel explicitly (legacy rows may have neither).
        cart.send(:ensure_market_presence)
        cart.send(:ensure_channel_presence)
        cart.save!(validate: false)
        cart.update_columns(created_at: order.created_at, updated_at: order.updated_at)

        # Re-own every dual-FK record. Money records move, never copy.
        [
          Spree::LineItem, Spree::Fulfillment, Spree::Payment, Spree::PaymentSession,
          Spree::StockReservation, Spree::CouponCode, Spree::OrderPromotion,
          Spree::TaxLine, Spree::Discount, Spree::Fee
        ].each do |klass|
          klass.unscoped.where(order_id: order.id).update_all(cart_id: cart.id, order_id: nil)
        end

        # Order-owned support rows that don't survive the conversion: the
        # order row must go, and these reference it without a cart leg.
        Spree::FulfillmentItem.unscoped.where(order_id: order.id).update_all(order_id: nil)
        state_changes.where(stateful_type: 'Spree::Order', stateful_id: order.id).delete_all

        order.delete
        stats[:converted] += 1
      end
    rescue StandardError => e
      stats[:errored] += 1
      puts "ERROR order #{order.number}: #{e.class} #{e.message}"
    end

    [plain_ids, with_sessions_ids].each do |ids|
      ids.each_slice(batch_size) do |slice|
        Spree::Order.unscoped.where(id: slice).each { |order| convert.call(order) }
        print '.'
      end
    end

    puts
    stats.each { |key, value| puts "#{key}: #{value}" }
    # Fail the step so the walk does not stamp 6.0: once stamped, the task
    # skips and these orders would never be retried.
    abort "#{stats[:errored]} orders failed to convert; fix them and run the task again." if stats[:errored].positive?

    puts 'migrate_incomplete_orders_to_carts done.'
  end
end
