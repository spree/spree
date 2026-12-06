import { resolve } from 'node:path'
import { type APIRequestContext, expect, test } from '@playwright/test'
import { login, section } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

test.use({ trace: 'off' })

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A buyer fills a cart at their company's catalog price, then leaves the
// company before checking out. `named` carts chose the company; the others
// belonged to it as the buyer's only membership.
function bootstrapCart(stamp: number, named: boolean) {
  return JSON.parse(
    runRailsBootstrap(
      `
      require 'factory_bot'
      require 'spree/testing_support/factories'
      require 'spree/api/testing_support/v3/base'
      Spree::Events.disable!
      include FactoryBot::Syntax::Methods
      store = create(:store, name: 'ZZ Company standing ${stamp}')
      admin = Spree.admin_user_class.first!
      store.add_user(admin, Spree::Role.default_admin_role(store))
      Spree::Current.store = store
      create(:stock_location, store: store)
      create(:delivery_method, store: store)
      method = create(:check_payment_method, store: store)
      customer = create(:customer)
      company = create(:company, store: store)
      membership = create(:company_membership, company: company, customer: customer)
      product = create(:product, store: store, name: 'Standing check ${stamp}', price: 50, sku: 'STANDING-${stamp}')
      price_list = create(:price_list, store: store, status: 'active')
      create(:price, variant: product.default_variant, currency: store.default_currency, amount: 5, price_list: price_list)
      create(:catalog_assignment, catalog: create(:catalog, store: store, price_list: price_list), assignable: company)
      cart = create(:cart_ready_for_delivery, store: store, line_items_count: 0, customer: customer, email: customer.email)
      cart.update!(company: company) if ${named}
      line = create(:line_item, cart: cart, order: nil, variant: product.default_variant)
      line.update_columns(price: 50)
      cart.rebuild_fulfillments!
      cart.set_fulfillments_cost
      cart.recalculate_totals!
      create(:payment, cart: cart, order: nil, payment_method: method, source: nil, amount: cart.reload.total)
      line.update_columns(price: 5, price_list_id: price_list.id)
      cart.recalculate_totals!
      membership.destroy!
      create(:company_membership, company: create(:company, store: store), customer: customer) if ${named}
      key = create(:api_key, :publishable, store: store)
      puts({store: store.prefixed_id, cart: cart.prefixed_id, key: key.plaintext_token, method: method.prefixed_id,
            jwt: Spree::Api::V3::TestingSupport.generate_jwt(customer)}.to_json)
    `,
      railsEnv,
    ),
  )
}

function completeCart(
  request: APIRequestContext,
  fixture: { cart: string; key: string; jwt: string },
) {
  const rails = `http://localhost:${process.env.E2E_RAILS_PORT || '3010'}`
  return request.post(`${rails}/api/v3/store/carts/${fixture.cart}/complete`, {
    headers: { 'X-Spree-API-Key': fixture.key, Authorization: `Bearer ${fixture.jwt}` },
    data: {},
  })
}

test('an order placed after the buyer left the company is charged the list price', async ({
  page,
  request,
}) => {
  test.setTimeout(120_000)
  const fixture = bootstrapCart(Date.now(), false)
  const completed = await completeCart(request, fixture)
  expect(completed.status()).toBe(200)
  const order = await completed.json()

  await login(page)
  await page.goto(`/${fixture.store}/orders/${order.id}`)
  const summary = section(page, /^summary$/i)
  await expect(summary.getByText(/^subtotal$/i).locator('..')).toContainText('$50.00', {
    timeout: 15_000,
  })
})

// Neither the company the cart named nor the buyer's other one is what the
// sale was for, so no order reaches the merchant until the buyer chooses.
test('a cart naming a company the buyer has left is refused at checkout', async ({ request }) => {
  test.setTimeout(120_000)
  const fixture = bootstrapCart(Date.now(), true)
  const rails = `http://localhost:${process.env.E2E_RAILS_PORT || '3010'}`
  const session = await request.post(
    `${rails}/api/v3/store/carts/${fixture.cart}/payment_sessions`,
    {
      headers: { 'X-Spree-API-Key': fixture.key, Authorization: `Bearer ${fixture.jwt}` },
      data: { payment_method_id: fixture.method },
    },
  )
  expect(session.status()).toBe(422)
  expect(await session.text()).toContain('company_unavailable')

  const completed = await completeCart(request, fixture)

  expect(completed.status()).toBe(422)
  expect(await completed.text()).toContain('You can no longer buy for this company')
})
