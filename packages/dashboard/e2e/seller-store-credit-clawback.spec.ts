import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_PROMO_SKU, FIXTURE_SELLER_PASSWORD, login, sellerLogin } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

// A claim paid back as store credit writes no refund, and the seller used to
// keep their whole earning for an order the customer had been paid back on.

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

type Fixture = { order_id: string; order_number: string; seller_email: string }

// A seller of its own, with one shipped and paid $40.00 order that has
// already earned them $40.00 and an approved claim against it, so nothing
// here changes what the shared ledger seller's specs read. Written directly:
// a seller order needs a split checkout and fulfilment an E2E run cannot reach.
function seedEarnedSellerOrder(): Fixture {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      s = Spree::Store.default
      seller = s.sellers.create!(name: 'E2E Credit Seller ${stamp}', status: 'approved')
      user = Spree.admin_user_class.create!(email: 'e2e-credit-seller-${stamp}@example.com', password: '${FIXTURE_SELLER_PASSWORD}', password_confirmation: '${FIXTURE_SELLER_PASSWORD}', first_name: 'Cara', last_name: 'Credit')
      seller.add_user(user)
      customer = Spree.customer_class.create!(email: 'e2e-credit-buyer-${stamp}@example.com', password: '${FIXTURE_SELLER_PASSWORD}', password_confirmation: '${FIXTURE_SELLER_PASSWORD}')
      variant = Spree::Variant.find_by!(sku: '${FIXTURE_PROMO_SKU}')
      order = Spree::Order.create!(store: s, seller: seller, customer: customer, currency: s.default_currency, email: customer.email, status: 'placed', completed_at: Time.current)
      parcel = order.fulfillments.new(stock_location: s.stock_locations.first, status: 'fulfilled').tap { |f| f.save!(validate: false) }
      line = order.line_items.new(variant: variant, quantity: 1, price: 40, currency: s.default_currency, seller: seller, target_fulfillment: parcel).tap { |li| li.save!(validate: false) }
      parcel.fulfillment_items.create!(variant: variant, line_item: line, order: order, quantity: 1, status: 'shipped')
      order.recalculate_totals!
      order.payments.new(payment_method: s.payment_methods.first, amount: order.total, status: 'completed').save!(validate: false)
      Spree::SellerTransfers::Create.call(order: order.reload)
      claim = Spree::Claim.new(store: s, order: order, status: 'approved', approved_at: Time.current, memo: 'Arrived broken')
      claim.claim_line_items.build(line_item: line, variant: variant, quantity: 1, refund_amount: 40, description: 'Arrived broken')
      claim.save!
      puts({ order_id: order.prefixed_id, order_number: order.number, seller_email: user.email }.to_json)
    `,
      railsEnv,
    ),
  ) as Fixture
}

/** The Claims card on the order page. */
function claimsCard(page: Page) {
  return page
    .locator('[data-slot="section"]')
    .filter({ has: page.getByRole('heading', { name: /^claims/i }) })
    .first()
}

test.describe('store credit on a seller order', () => {
  test.slow()

  let fixture: Fixture

  test.beforeAll(() => {
    test.setTimeout(120_000)
    fixture = seedEarnedSellerOrder()
  })

  test('comes out of what the seller earned', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/orders/${fixture.order_id}`)

    const claims = claimsCard(page)
    await expect(claims.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })
    await claims.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: /^resolve$/i }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /^resolve claim$/i })).toBeVisible()
    // Store credit is the default way a claim pays the customer back.
    await dialog.getByLabel(/^refund amount$/i).fill('40')
    await dialog.getByRole('button', { name: /^resolve$/i }).click()
    await expect(claims.getByText(/^resolved$/i)).toBeVisible({ timeout: 15_000 })

    await page.context().clearCookies()
    await sellerLogin(page, fixture.seller_email)
    await page
      .getByRole('link', { name: /^earnings$/i })
      .first()
      .click()
    await expect(page.getByRole('heading', { name: /^earnings$/i, level: 1 })).toBeVisible({
      timeout: 15_000,
    })

    // The clawback is written by a background listener, so wait for it.
    const refund = page
      .getByRole('row')
      .filter({ hasText: /refund/i })
      .filter({ hasText: fixture.order_number })
    await expect(async () => {
      await page.reload()
      await expect(refund.first()).toBeVisible({ timeout: 3_000 })
    }).toPass({ timeout: 30_000 })
    await expect(refund.first()).toContainText('$40.00')
    const earned = page.getByRole('term').filter({ hasText: /^earned$/i })
    await expect(earned.locator('xpath=following-sibling::dd[1]')).toHaveText('$0.00')
  })
})
