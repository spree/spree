import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

test.use({ trace: 'off' })

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A staff draft given a limited promotion while uses were left, whose last
// use another order took before the draft was completed.
function bootstrapDraft(stamp: number) {
  return JSON.parse(
    runRailsBootstrap(
      `
      Spree::Events.disable!
      store = Spree::Store.default
      Spree::Current.store = store
      promotion = Spree::Promotion.create!(store: store, kind: 'automatic', usage_limit: 2, name: 'Last use ${stamp}')
      Spree::Promotion::Actions::CreateAdjustment.create!(
        promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
      )
      variant = Spree::Product.create!(store: store, channels: [store.default_channel], name: 'Promotion limit ${stamp}', status: 'active',
                                       sku: 'E2E-PROMO-LIMIT-${stamp}', prices: [{ currency: 'USD', amount: 19.99 }]).default_variant
      variant.update!(track_inventory: false)
      address = { first_name: 'John', last_name: 'Doe', address1: '10 Lovely Street', city: 'New York',
                  country_code: 'US', state_code: 'NY', postal_code: '10118', phone: '555-555-0199' }
      draft, other_order = %w[e2e-promotion-limit-${stamp} e2e-promotion-other-${stamp}].map do |buyer|
        order = Spree::Order.create!(store: store, currency: 'USD', email: "#{buyer}@example.com",
                                     bill_address: Spree::Address.new(address), ship_address: Spree::Address.new(address))
        order.line_items.create!(variant: variant, quantity: 1, price: 10, currency: 'USD')
        order.fulfillments.create!(cost: 100, stock_location: store.stock_locations.first)
        order.recalculate_totals!
        order
      end
      [draft, other_order].each do |order|
        promotion.activate(order: order)
        order.recalculate_totals!
      end
      other_order.update_columns(completed_at: Time.current, status: 'placed')
      promotion.update_column(:usage_limit, 1)
      puts({ store: store.prefixed_id, order: draft.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  )
}

test('refuses to complete a draft whose limited promotion has no uses left', async ({ page }) => {
  test.setTimeout(120_000)
  const fixture = bootstrapDraft(Date.now())
  await login(page)

  await page.goto(`/${fixture.store}/orders/${fixture.order}`)
  const complete = page.getByRole('button', { name: /^complete order$/i })
  await expect(complete).toBeVisible({ timeout: 15_000 })
  await complete.click()
  await page
    .getByRole('dialog')
    .getByRole('button', { name: /^complete order$/i })
    .click()

  await expect(page.getByText(/promotion no longer available for this order/i)).toBeVisible({
    timeout: 15_000,
  })
  await page.reload()
  await expect(page.getByRole('button', { name: /^complete order$/i })).toBeVisible({
    timeout: 15_000,
  })
})
