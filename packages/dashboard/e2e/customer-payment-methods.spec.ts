import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// Saved cards and sources come from a checkout, which the Admin API cannot
// stand in for, so they are written directly.
function seedCustomer() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      customer = Spree.customer_class.create!(email: 'e2e-wallet-${stamp}@example.com', password: 'spree123', password_confirmation: 'spree123')
      Spree::CreditCard.create!(customer: customer, payment_method: bogus, imported: true, cc_type: 'visa', last_digits: '4242', month: 12, year: Date.current.year + 2, name: 'Ada Lovelace', default: true, wallet: { 'type' => 'apple_pay' }, gateway_customer_profile_id: 'BGS-E2E-W-${stamp}')
      Spree::CreditCard.create!(customer: customer, payment_method: bogus, imported: true, cc_type: 'master', last_digits: '4444', month: 1, year: Date.current.year - 1, name: 'Ada Lovelace', gateway_customer_profile_id: 'BGS-E2E-X-${stamp}')
      Spree::PaymentSource.create!(customer: customer, payment_method: bogus, gateway_payment_profile_id: 'BGS-E2E-S-${stamp}')
      puts({ customer_id: customer.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { customer_id: string }
}

test.describe('customer payment methods', () => {
  test("lists a customer's saved cards and other ways to pay", async ({ page }) => {
    const { customer_id } = seedCustomer()
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/customers/${customer_id}`)

    const section = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /saved payment methods/i }) })
    const rows = section.getByTestId('customer-payment-method-row')
    await expect(rows).toHaveCount(3, { timeout: 15_000 })
    await expect(section.getByRole('heading')).toContainText('3')

    const visa = rows.filter({ hasText: 'Visa •••• 4242' })
    await expect(visa).toContainText('Default')
    await expect(visa).toContainText('Apple Pay')
    await expect(visa).not.toContainText('Expired')
    // Which payment method it was saved with.
    await expect(visa).toContainText(FIXTURE_BOGUS_GATEWAY)

    await expect(rows.filter({ hasText: 'Mastercard •••• 4444' })).toContainText('Expired')
    await expect(rows.filter({ hasText: 'Payment Source' })).toBeVisible()
  })

  test('removes a saved card and a saved source after confirming', async ({ page }) => {
    const { customer_id } = seedCustomer()
    const creds = await login(page)
    await page.goto(`/${creds.comma_store_id}/customers/${customer_id}`)

    const section = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /saved payment methods/i }) })
    const rows = section.getByTestId('customer-payment-method-row')
    await expect(rows).toHaveCount(3, { timeout: 15_000 })

    const remove = async (text: string) => {
      await rows
        .filter({ hasText: text })
        .getByRole('button', { name: /actions/i })
        .click()
      await page.getByRole('menuitem', { name: 'Remove' }).click()
      const dialog = page.getByRole('dialog')
      await expect(dialog).toContainText(text)
      await dialog.getByRole('button', { name: 'Remove' }).click()
    }

    await remove('Mastercard •••• 4444')
    await expect(rows).toHaveCount(2)
    await remove('Payment Source')
    await expect(rows).toHaveCount(1)

    await page.reload()
    await expect(rows).toHaveCount(1, { timeout: 15_000 })
    await expect(rows).toContainText('Visa •••• 4242')
  })

  test('says so when the customer has saved nothing', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /new customer/i }).click()
    await page.locator('#email').fill(`e2e-no-wallet-${Date.now()}@example.com`)
    await page.getByRole('button', { name: /^create customer$/i }).click()

    await expect(page.getByText('No saved payment methods')).toBeVisible({ timeout: 15_000 })
  })
})
