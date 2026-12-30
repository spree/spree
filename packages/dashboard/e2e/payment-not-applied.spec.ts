import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

// A provider such as Adyen cannot cancel a session once the buyer pressed
// Pay, so a second tab can pay an order already paid. Spree records that
// payment and refunds it in full rather than keep it.

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A placed order of the test's own, paid through the comma store's Bogus
// gateway, then a second Bogus session for it settled by the gateway's
// webhook. Written directly: placing the order needs a full checkout.
function seedDoublePaidOrder() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      card = Spree::CreditCard.find_by!(payment_method: bogus, gateway_customer_profile_id: 'BGS-E2E')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: 'e2e-double-${stamp}@example.com', status: 'placed', completed_at: Time.current)
      parcel = order.fulfillments.new(stock_location: store.stock_locations.first).tap { |f| f.save!(validate: false) }
      order.line_items.new(variant: Spree::Variant.where(is_master: false).first, quantity: 1, price: 20, currency: 'EUR', target_fulfillment: parcel).save!(validate: false)
      order.recalculate_totals!
      order.payments.create!(payment_method: bogus, source: card, amount: order.total, status: 'completed', response_code: 'BGS-E2E-PAID-${stamp}')
      second = Spree::PaymentSessions::Bogus.create!(order: order, payment_method: bogus, amount: order.total, currency: 'EUR', external_id: 'bogus_e2e_${stamp}')
      Spree::Payments::HandleWebhook.call(payment_method: bogus, action: :captured, payment_session: second)
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

async function openOrder(page: Page) {
  const { order_id: orderId } = seedDoublePaidOrder()
  const creds = await login(page)
  await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)
}

const paymentRows = (page: Page) =>
  page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })

test.describe('a second payment Spree did not apply', () => {
  // Seeding boots Rails once per test.
  test.describe.configure({ timeout: 90_000 })

  test('is listed as invalid with its refund while the order reads paid', async ({ page }) => {
    await openOrder(page)

    await expect(paymentRows(page)).toHaveCount(2, { timeout: 15_000 })
    const returned = paymentRows(page).filter({ hasText: /invalid/i })
    await expect(returned).toHaveCount(1)
    await expect(page.getByText(/^paid$/i).first()).toBeVisible()
    await expect(page.getByText(/partially refunded/i)).toHaveCount(0)

    await returned.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: 'View details' }).click()

    // The seeded gateway answers refunds as Adyen does, confirming them
    // later; the order reads paid meanwhile.
    const refund = page.getByTestId('payment-refund-row')
    await expect(refund).toHaveCount(1)
    await expect(refund).toContainText(/requested/i)
  })
})
