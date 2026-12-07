import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A method that needs a source and cannot charge a saved one with no buyer
// present, as a provider that takes payment only at checkout.
const CHECKOUT_ONLY_METHOD = 'E2E Checkout Only'

// A placed, unpaid order whose customer has a card saved at checkout. The
// card comes from a checkout, which the Admin API cannot stand in for, so it
// is written directly.
function seedUnpaidOrder() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      store.payment_methods.where(type: 'Spree::Gateway::CustomPaymentSourceMethod').first_or_create!(name: '${CHECKOUT_ONLY_METHOD}', active: true, storefront_visible: false)
      customer = Spree.customer_class.create!(email: 'e2e-unpaid-${stamp}@example.com', password: 'spree123', password_confirmation: 'spree123')
      Spree::CreditCard.create!(customer: customer, payment_method: bogus, imported: true, cc_type: 'visa', last_digits: '4242', month: 12, year: Date.current.year + 2, name: 'Ada Lovelace', gateway_customer_profile_id: 'BGS-E2E-U-${stamp}')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: customer.email, customer: customer, status: 'placed', completed_at: Time.current, total: 20)
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

// A placed order with a saved-card payment that failed: declined before it
// was authorized, or authorized and then refused at capture.
function seedFailedPayment(stage: 'declined' | 'capture_refused') {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      customer = Spree.customer_class.create!(email: 'e2e-failed-${stamp}@example.com', password: 'spree123', password_confirmation: 'spree123')
      card = Spree::CreditCard.create!(customer: customer, payment_method: bogus, imported: true, cc_type: 'visa', last_digits: '1881', month: 12, year: Date.current.year + 2, name: 'Ada Lovelace', gateway_customer_profile_id: 'BGS-E2E-F-${stamp}')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: customer.email, customer: customer, status: 'placed', completed_at: Time.current, total: 20)
      payment = order.payments.create!(payment_method: bogus, source: card, amount: 20, status: 'failed')
      if '${stage}' == 'capture_refused'
        payment.update_columns(response_code: 'BGS-E2E-AUTH-${stamp}')
        payment.capture_events.create!(amount: 20, status: 'failed')
      end
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

test.describe('charging a saved card on a placed order', () => {
  // Seeding boots Rails, so the tests share one order and run in order.
  test.describe.configure({ mode: 'serial', timeout: 90_000 })

  let orderId: string
  test.beforeAll(() => {
    orderId = seedUnpaidOrder().order_id
  })

  test('offers only the methods that can charge a saved card', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    const payments = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /^payments/i }) })
    await payments.getByRole('button', { name: /^add$/i }).click({ timeout: 15_000 })
    await page.getByRole('dialog').locator('#pay-method').click()

    await expect(page.getByRole('option', { name: FIXTURE_BOGUS_GATEWAY })).toBeVisible()
    await expect(page.getByRole('option', { name: CHECKOUT_ONLY_METHOD })).toHaveCount(0)
  })

  test('adds a payment with the saved card and captures it at once', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    const payments = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /^payments/i }) })
    await payments.getByRole('button', { name: /^add$/i }).click({ timeout: 15_000 })

    const dialog = page.getByRole('dialog')
    await dialog.locator('#pay-method').click()
    await page.getByRole('option', { name: FIXTURE_BOGUS_GATEWAY }).click()
    await dialog.locator('#pay-source').click()
    await page.getByRole('option', { name: /4242/ }).click()
    await dialog.getByRole('switch').click()
    await dialog.getByRole('button', { name: /^add$/i }).click()
    await expect(dialog).toBeHidden({ timeout: 15_000 })

    // The card is charged: the fixture gateway answers a capture by asking
    // for it, and confirms it later.
    const row = payments.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(row.getByText(/^capture requested$/i)).toBeVisible({ timeout: 15_000 })
  })
})

test.describe('a failed saved-card payment', () => {
  // Seeding boots Rails once per test.
  test.describe.configure({ timeout: 90_000 })

  async function openMenu(page: Page, orderId: string) {
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)
    const row = page.getByTestId('payment-item').filter({ hasText: /1881/ })
    await expect(row.getByText(/^failed$/i)).toBeVisible({ timeout: 15_000 })
    await row.getByRole('button', { name: /^actions$/i }).click()
    return row
  }

  async function confirm(page: Page, label: RegExp) {
    await page
      .getByRole('alertdialog')
      .or(page.getByRole('dialog'))
      .getByRole('button', { name: label })
      .click()
  }

  test('a declined one can be authorized again, and is then offered for capture only', async ({
    page,
  }) => {
    const { order_id: orderId } = seedFailedPayment('declined')
    const row = await openMenu(page, orderId)

    await expect(page.getByRole('menuitem', { name: /^capture$/i })).toBeVisible()
    await page.getByRole('menuitem', { name: /^authorize$/i }).click()
    await confirm(page, /^authorize$/i)

    await expect(row.getByText(/^authorized$/i)).toBeVisible({ timeout: 15_000 })
    await row.getByRole('button', { name: /^actions$/i }).click()
    await expect(page.getByRole('menuitem', { name: /^capture$/i })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: /^authorize$/i })).toHaveCount(0)
  })

  test('one whose capture was refused is captured again, not authorized again', async ({
    page,
  }) => {
    const { order_id: orderId } = seedFailedPayment('capture_refused')
    const row = await openMenu(page, orderId)

    await expect(page.getByRole('menuitem', { name: /^authorize$/i })).toHaveCount(0)
    await page.getByRole('menuitem', { name: /^retry capture$/i }).click()
    await confirm(page, /^retry capture$/i)

    // The fixture gateway answers a capture by asking for it.
    await expect(row.getByText(/^capture requested$/i)).toBeVisible({ timeout: 15_000 })
  })
})
