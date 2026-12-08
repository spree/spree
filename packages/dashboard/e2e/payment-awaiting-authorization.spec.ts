import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

// A provider such as Adyen can settle a payment it has only received, which
// cannot be captured until the provider authorises it. The seeded Bogus
// gateway refuses to capture a payment marked that way.

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A placed order of the test's own with a pending payment on the comma
// store's Bogus gateway, marked or not. Written directly: settling a payment
// needs a full checkout.
function seedOrder(awaitingAuthorization: boolean) {
  const stamp = Date.now()
  const metadata = awaitingAuthorization ? "{ 'bogus_awaiting_authorization' => true }" : '{}'
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      card = Spree::CreditCard.find_by!(payment_method: bogus, gateway_customer_profile_id: 'BGS-E2E')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: 'e2e-awaiting-${stamp}@example.com', status: 'placed', completed_at: Time.current, total: 20)
      order.payments.create!(payment_method: bogus, source: card, amount: 20, status: 'pending', response_code: 'BGS-E2E-AWAIT-${stamp}', metadata: ${metadata})
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

async function openOrder(page: Page, awaitingAuthorization: boolean) {
  const { order_id: orderId } = seedOrder(awaitingAuthorization)
  const creds = await login(page)
  await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)
}

const paymentRow = (page: Page) =>
  page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })

test.describe('a payment its provider has not authorised yet', () => {
  // Seeding boots Rails once per test.
  test.describe.configure({ timeout: 90_000 })

  test('reads pending and offers no capture', async ({ page }) => {
    await openOrder(page, true)

    await expect(paymentRow(page).getByText('Pending')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /^capture/i })).toHaveCount(0)
    await paymentRow(page)
      .getByRole('button', { name: /^actions$/i })
      .click()
    await expect(page.getByRole('menuitem', { name: 'View details' })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: 'Capture' })).toHaveCount(0)
  })

  test('reads authorized and offers a capture once authorised', async ({ page }) => {
    await openOrder(page, false)

    await expect(paymentRow(page).getByText('Authorized')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /^capture/i })).toBeVisible()
  })
})
