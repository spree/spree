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
      require 'spree/api/testing_support/v3/base'
      Spree::Events.disable!
      store = Spree::Store.create!(name: 'ZZ Company standing ${stamp}', code: 'standing-${stamp}', url: 'www.example.com',
                                   mail_from_address: 'no-reply@example.com', default_currency: 'USD')
      admin = Spree.admin_user_class.first!
      store.add_user(admin, Spree::Role.default_admin_role(store))
      Spree::Current.store = store
      store.stock_locations.create!(name: 'Warehouse', country_code: 'US', state_code: 'NY',
                                    backorderable_default: true, propagate_all_variants: true)
      Spree::DeliveryMethod.create!(store: store, name: 'UPS Ground', calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10))
      method = Spree::PaymentMethod::Check.create!(store: store, name: 'Check')
      customer = Spree.customer_class.create!(store: store, email: 'standing-${stamp}@example.com', password: 'secret123')
      company = Spree::Company.create!(store: store, name: 'Acme ${stamp}')
      membership = Spree::CompanyMembership.create!(company: company, customer: customer)
      product = Spree::Product.create!(store: store, channels: [store.default_channel], name: 'Standing check ${stamp}', sku: 'STANDING-${stamp}', status: 'active',
                                       prices: [{ currency: 'USD', amount: 50 }])
      price_list = Spree::PriceList.create!(store: store, name: 'Wholesale', status: 'active')
      Spree::Price.create!(variant: product.default_variant, currency: store.default_currency, amount: 5, price_list: price_list)
      catalog = Spree::Catalog.create!(store: store, name: 'Wholesale', active: true, price_list: price_list)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      address = { first_name: 'John', last_name: 'Doe', address1: '10 Lovely Street', city: 'New York',
                  country_code: 'US', state_code: 'NY', postal_code: '10118', phone: '555-555-0199' }
      cart = Spree::Cart.create!(store: store, currency: 'USD', customer: customer, email: customer.email,
                                 ship_address: Spree::Address.new(address), bill_address: Spree::Address.new(address))
      cart.update!(company: company) if ${named}
      line = cart.line_items.create!(variant: product.default_variant, quantity: 1, price: 50, currency: 'USD')
      line.update_columns(price: 50)
      cart.rebuild_fulfillments!
      cart.set_fulfillments_cost
      cart.recalculate_totals!
      cart.payments.create!(payment_method: method, amount: cart.reload.total)
      line.update_columns(price: 5, price_list_id: price_list.id)
      cart.recalculate_totals!
      membership.destroy!
      Spree::CompanyMembership.create!(company: Spree::Company.create!(store: store, name: 'Next employer'), customer: customer) if ${named}
      key = Spree::ApiKey.create!(store: store, name: 'Storefront', key_type: 'publishable', server_side: false)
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
