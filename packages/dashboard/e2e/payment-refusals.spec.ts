import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A placed order with an authorized payment the Bogus gateway will refuse to
// capture: it captures only references it issued, which start with BGS-.
// Written directly: authorizing a card needs a full checkout.
function seedRefusedCapture() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      card = Spree::CreditCard.find_by!(payment_method: bogus, gateway_customer_profile_id: 'BGS-E2E')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: 'e2e-refused-${stamp}@example.com', status: 'placed', completed_at: Time.current, total: 20)
      order.payments.create!(payment_method: bogus, source: card, amount: 20, status: 'pending', response_code: 'DECLINE-${stamp}')
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

// A placed order paid in full by a payment the Bogus gateway will refuse to
// refund: it refunds no authorization starting with DECLINE-.
function seedRefusedRefund() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      card = Spree::CreditCard.find_by!(payment_method: bogus, gateway_customer_profile_id: 'BGS-E2E')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: 'e2e-refund-refused-${stamp}@example.com', status: 'placed', completed_at: Time.current, total: 20)
      payment = order.payments.create!(payment_method: bogus, source: card, amount: 20, status: 'completed', response_code: 'DECLINE-REFUND-${stamp}')
      payment.capture_events.create!(amount: 20, status: 'completed')
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

test.describe('a payment the gateway refuses', () => {
  // Seeding boots Rails once per test.
  test.describe.configure({ timeout: 90_000 })

  test('says why a capture was refused and shows the payment failed without a reload', async ({
    page,
  }) => {
    const { order_id: orderId } = seedRefusedCapture()
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await row.getByRole('button', { name: /^actions$/i }).click({ timeout: 15_000 })
    await page.getByRole('menuitem', { name: 'Capture' }).click()
    await page
      .getByRole('alertdialog')
      .or(page.getByRole('dialog'))
      .getByRole('button', { name: /^capture$/i })
      .click()

    // The reason shows in a toast and on the payment row at once; the row is
    // the one that matters, and asking the whole page finds both.
    await expect(row.getByText('Bogus Gateway: Forced failure')).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/^failed$/i)).toBeVisible()

    // The reason is kept on the payment, so it is still there after a reload.
    await page.reload()
    await expect(row.getByText(/^failed$/i)).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText('Bogus Gateway: Forced failure')).toBeVisible()
  })
})

test.describe('a refund the gateway refuses', () => {
  test.describe.configure({ timeout: 90_000 })

  test('is kept on the payment as failed, with the reason', async ({ page }) => {
    const { order_id: orderId } = seedRefusedRefund()
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await row.locator('[data-payment-open]').click({ timeout: 15_000 })
    const sheet = page.getByRole('dialog')
    await sheet.getByRole('button', { name: /^refund$/i }).click()
    await page
      .getByRole('dialog', { name: /refund payment/i })
      .getByRole('button', { name: /^refund/i })
      .click()

    await expect(page.getByText(/Bogus Gateway: Refund declined/).first()).toBeVisible({
      timeout: 15_000,
    })

    // Kept after a reload, as the refunds list of the payment.
    await page.reload()
    await row.locator('[data-payment-open]').click({ timeout: 15_000 })
    await expect(
      page.getByRole('dialog').getByText('Reason: Bogus Gateway: Refund declined'),
    ).toBeVisible({ timeout: 15_000 })
  })
})
