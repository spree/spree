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
      require 'factory_bot'
      require 'spree/testing_support/factories'
      Spree::Events.disable!
      include FactoryBot::Syntax::Methods
      store = Spree::Store.default
      Spree::Current.store = store
      promotion = create(:promotion, :with_order_adjustment, kind: :automatic, store: store,
                         usage_limit: 2, name: 'Last use ${stamp}')
      variant = create(:product, store: store, name: 'Promotion limit ${stamp}',
                       sku: 'E2E-PROMO-LIMIT-${stamp}').default_variant
      variant.update!(track_inventory: false)
      draft = create(:order_with_line_items, store: store, variants: [variant],
                     email: 'e2e-promotion-limit-${stamp}@example.com')
      other_order = create(:order_with_line_items, store: store, variants: [variant])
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
