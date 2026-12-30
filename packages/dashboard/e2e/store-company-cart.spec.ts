import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

test.use({ trace: 'off' })

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// The dashboard has no screen for an open cart's company, so this checks what
// the shopper's own requests answer.
test('reprices every cart line when the buyer chooses, switches or clears a company', async ({
  request,
}) => {
  test.setTimeout(120_000)
  const stamp = Date.now()
  const fixture = JSON.parse(
    runRailsBootstrap(
      `
      require 'spree/api/testing_support/v3/base'
      Spree::Events.disable!
      store = Spree::Store.create!(name: 'ZZ Company cart ${stamp}', code: 'company-cart-${stamp}', url: 'www.example.com',
                                   mail_from_address: 'no-reply@example.com', default_currency: 'USD')
      Spree::Current.store = store
      store.stock_locations.create!(name: 'Warehouse', country_code: 'US', state_code: 'NY',
                                    backorderable_default: true, propagate_all_variants: true)
      customer = Spree.customer_class.create!(store: store, email: 'company-cart-${stamp}@example.com', password: 'secret123')
      variants = Array.new(2) do |index|
        Spree::Product.create!(store: store, channels: [store.default_channel], name: "Company cart #{index}", status: 'active',
                               sku: "COMPANY-CART-${stamp}-#{index}", prices: [{ currency: 'USD', amount: 10 }]).default_variant
      end
      companies = [7, 13].map do |amount|
        company = Spree::Company.create!(store: store, name: "Company at #{amount}")
        Spree::CompanyMembership.create!(company: company, customer: customer)
        price_list = Spree::PriceList.create!(store: store, name: company.name, status: 'active')
        variants.each { |variant| Spree::Price.create!(variant: variant, price_list: price_list, currency: 'USD', amount: amount) }
        catalog = Spree::Catalog.create!(store: store, name: company.name, active: true, price_list: price_list)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        company
      end
      # The second company buys only the first item, and at least five of it.
      second_catalog = companies.last.catalogs.first
      second_catalog.update!(minimum_order_quantity: 5)
      Spree::CatalogProduct.create!(catalog: second_catalog, product: variants.first.product)
      cart = Spree::Cart.create!(store: store, currency: 'USD', customer: customer)
      key = Spree::ApiKey.create!(store: store, name: 'Storefront', key_type: 'publishable', server_side: false)
      puts({cart: cart.prefixed_id, key: key.plaintext_token, variants: variants.map(&:prefixed_id),
            companies: companies.map(&:prefixed_id), jwt: Spree::Api::V3::TestingSupport.generate_jwt(customer)}.to_json)
    `,
      railsEnv,
    ),
  ) as { cart: string; key: string; variants: string[]; companies: string[]; jwt: string }
  const rails = `http://localhost:${process.env.E2E_RAILS_PORT || '3010'}`
  const cartUrl = `${rails}/api/v3/store/carts/${fixture.cart}`
  const headers = { 'X-Spree-API-Key': fixture.key, Authorization: `Bearer ${fixture.jwt}` }
  const blocked = (cart: { requirements: { code: string }[] }) =>
    cart.requirements
      .map(({ code }) => code)
      .filter((code) => ['not_orderable', 'quantity_rule_violated'].includes(code))
      .sort()
  const prices = (cart: { items: { price: string }[] }) => cart.items.map((item) => item.price)

  const filled = await request.patch(cartUrl, {
    headers,
    data: { items: fixture.variants.map((variant_id) => ({ variant_id, quantity: 1 })) },
  })
  expect(filled.status()).toBe(200)
  expect(prices(await filled.json())).toEqual(['10.00', '10.00'])

  for (const [company_id, price, total, problems] of [
    [fixture.companies[0], '7.00', '14.00', []],
    [
      fixture.companies[1],
      '13.00',
      '26.00',
      ['not_orderable', 'quantity_rule_violated', 'quantity_rule_violated'],
    ],
    [null, '10.00', '20.00', []],
  ] as const) {
    const updated = await request.patch(cartUrl, { headers, data: { company_id } })
    expect(updated.status()).toBe(200)
    for (const answer of [updated, await request.get(cartUrl, { headers })]) {
      const cart = await answer.json()
      expect(cart.company_id).toBe(company_id)
      expect(prices(cart)).toEqual([price, price])
      expect(cart.item_total).toBe(total)
      expect(blocked(cart)).toEqual(problems)
    }
  }
})
