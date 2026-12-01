import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

test.use({ trace: 'off' })

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A warehouse that cannot deliver to the address has stock on hand, so the
// variant-wide stock check passes. The warehouse that does deliver may still
// backorder no more than the variant's backorder limit.
test('a cart backorders no more than the backorder limit at the warehouse serving its address', async ({
  request,
}) => {
  test.setTimeout(120_000)
  const fixture = JSON.parse(
    runRailsBootstrap(
      `
      require 'factory_bot'
      require 'spree/testing_support/factories'
      Spree::Events.disable!
      include FactoryBot::Syntax::Methods
      store = create(:store, name: 'ZZ Backorder limit ${Date.now()}', preferred_stock_reservations_enabled: true)
      Spree::Current.store = store
      netherlands = Spree::Country.by_iso('NL')
      us_warehouse = create(:stock_location, store: store, name: 'US Warehouse ${Date.now()}', default: true, propagate_all_variants: false)
      nl_warehouse = create(:stock_location, store: store, name: 'NL Warehouse ${Date.now()}', propagate_all_variants: false, country: netherlands)
      product = create(:product, store: store, name: 'Canvas Tote', sku: 'TOTE-${Date.now()}')
      variant = product.default_variant
      variant.update!(backorder_limit: 3)
      variant.stock_levels.where.not(stock_location: [us_warehouse, nl_warehouse]).destroy_all
      us_warehouse.stock_level_or_create(variant).tap do |level|
        level.update!(backorderable: false)
        level.set_count_on_hand(10)
      end
      nl_level = nl_warehouse.stock_level_or_create(variant).tap do |level|
        level.update!(backorderable: true)
        level.set_count_on_hand(0)
      end

      profile = variant.resolved_delivery_profile
      us_group = profile.default_origin_group
      eu_group = profile.delivery_origin_groups.create!(name: 'EU ${Date.now()}')
      us_group.stock_locations = [us_warehouse]
      eu_group.stock_locations = [nl_warehouse]
      us_zone = create(:delivery_zone_with_country, store: store, delivery_profile: profile,
                                                    delivery_origin_group: us_group, country: Spree::Country.by_iso('US'))
      eu_zone = create(:delivery_zone_with_country, store: store, delivery_profile: profile,
                                                    delivery_origin_group: eu_group, country: netherlands)
      create(:delivery_method, name: 'US Ground', store: store, delivery_profile: profile,
                               delivery_origin_group: us_group, delivery_zone: us_zone)
      create(:delivery_method, name: 'EU Standard', store: store, delivery_profile: profile,
                               delivery_origin_group: eu_group, delivery_zone: eu_zone)

      cart = create(:cart, store: store, email: 'customer@example.com',
                           ship_address: create(:address, country: netherlands, state: nil, city: 'Amsterdam'))
      cart.market&.market_countries&.find_or_create_by!(country_code: 'NL')
      line = create(:line_item, cart: cart, order: nil, variant: variant, quantity: 5)
      cart.reload.rebuild_fulfillments!
      key = create(:api_key, :publishable, store: store)
      puts({cart: cart.prefixed_id, cart_id: cart.id, token: cart.token, key: key.plaintext_token, line: line.prefixed_id,
            nl_warehouse: nl_warehouse.prefixed_id, nl_level: nl_level.id}.to_json)
    `,
      railsEnv,
    ),
  )
  const rails = `http://localhost:${process.env.E2E_RAILS_PORT || '3010'}`
  const headers = { 'X-Spree-API-Key': fixture.key, 'X-Spree-Token': fixture.token }

  const read = await request.get(`${rails}/api/v3/store/carts/${fixture.cart}`, { headers })
  expect(read.status()).toBe(200)
  const cart = await read.json()
  expect(cart.fulfillments).toHaveLength(1)
  expect(cart.fulfillments[0].stock_location.id).toBe(fixture.nl_warehouse)
  expect(cart.fulfillments[0].items).toEqual([
    expect.objectContaining({ item_id: fixture.line, quantity: 3 }),
  ])
  expect(cart.requirements).toContainEqual(
    expect.objectContaining({ code: 'delivery_unavailable' }),
  )

  const completed = await request.post(`${rails}/api/v3/store/carts/${fixture.cart}/complete`, {
    headers,
    data: {},
  })
  expect(completed.ok()).toBe(false)

  const stock = JSON.parse(
    runRailsBootstrap(
      `
      level = Spree::StockLevel.find(${fixture.nl_level})
      puts({orders: Spree::Order.where(cart_id: ${fixture.cart_id}).complete.count, allocated: level.allocated_count}.to_json)
    `,
      railsEnv,
    ),
  )
  expect(stock).toEqual({ orders: 0, allocated: 0 })
})
