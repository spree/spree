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
# Once the conversion has finished (the 6.0 boundary is stamped, or an earlier
# run succeeded), every incomplete order was made by 6.0, staff draft orders
# included, so the task does nothing. Orders a 6.0 checkout created are never
# converted.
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
    step = Spree::MaintenanceTasks::Upgrade::IncompleteOrdersToCarts
    if step.finished?
      puts 'migrate_incomplete_orders_to_carts skipped: the conversion already succeeded, so incomplete ' \
           'orders left now (6.0 drafts, or orders a run with SKIP_FAILED_ROWS=true left behind) stay orders.'
      next
    end

    started_at = Time.current
    batch_size = ENV.fetch('BATCH_SIZE', 250).to_i
    stats = Hash.new(0)
    failures = []

    # spree_state_changes has no model anymore (removed in 6.0; the table
    # survives until 6.3 as legacy data), so read it anonymously.
    state_changes = Class.new(ActiveRecord::Base) { self.table_name = 'spree_state_changes' }

    incomplete = step.legacy_orders
    with_sessions_ids = incomplete.joins(:payment_sessions).distinct.ids
    plain_ids = incomplete.where.not(id: with_sessions_ids).ids

    puts "#{plain_ids.size} incomplete orders to convert (+#{with_sessions_ids.size} with payment sessions, converted last)"

    # A cart keeps its order's market when that market is its store's and
    # serves the ship address. Otherwise it takes the store's market that
    # serves the address in the order's currency, so checkout can go on. Failing
    # that, it keeps its store's market, else takes the store's market in the
    # order's currency, else the store's default or first market.
    # Spree::Current is the default store here, so a callback may have given
    # the order another store's market.
    market_for = lambda do |cart|
      own = cart.market if cart.market&.store_id == cart.store_id
      return own if own && cart.market_serves_address?(cart.ship_address)

      serving = Spree::Market.for_country(cart.ship_address&.country_code, store: cart.store)
      return serving if serving && serving.currency == cart.currency

      own ||
        Spree::Market.where(store_id: cart.store_id, currency: cart.currency).order(:position).first ||
        Spree::Market.default_for_store(cart.store)
    end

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
        # Written directly: the ship_address_id= and bill_address_id= writers
        # accept only address-book entries, and would drop a guest's address.
        cart[:ship_address_id] = order.ship_address_id
        cart[:bill_address_id] = order.bill_address_id
        # save!(validate: false) skips before_validation, so resolve the now
        # mandatory market/channel explicitly (legacy rows may have neither).
        # An order whose store has no market stays for a retry.
        cart.market = market_for.call(cart)
        raise "store #{order.store_id} has no market" if cart.market.nil?

        cart.send(:ensure_channel_presence)
        # spree_carts.locale is NOT NULL, but a legacy order's locale is
        # optional, and older orders may have none.
        cart.locale = cart.market.default_locale if cart.locale.blank?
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
      # A database error's later lines hold the failing row, customer data included.
      failures << "#{order.number}: #{e.class} #{e.message.lines.first&.strip}"
      puts "ERROR order #{failures.last}"
    end

    [plain_ids, with_sessions_ids].each do |ids|
      ids.each_slice(batch_size) do |slice|
        Spree::Order.unscoped.where(id: slice).find_each { |order| convert.call(order) }
        print '.'
      end
    end

    puts
    stats.each { |key, value| puts "#{key}: #{value}" }

    # Aborts so spree:upgrade stops here rather than completing over orders
    # that never became carts. A re-run retries only those: converted orders
    # are gone.
    if stats[:errored].positive?
      # The abort message is all a dashboard run records, so it names the
      # first failures too.
      unless ENV['SKIP_FAILED_ROWS'] == 'true'
        sample = failures.first(5).join('; ')
        sample += "; and #{failures.size - 5} more" if failures.size > 5
        abort "#{failures.size} order(s) could not be converted (#{sample}). " \
              'Re-run to retry them, or pass SKIP_FAILED_ROWS=true to accept the gap and continue.'
      end

      puts 'Continuing anyway (SKIP_FAILED_ROWS=true).'
    end
    step.record_direct_run!(started_at: started_at)
    puts 'migrate_incomplete_orders_to_carts done.'
  end
end
