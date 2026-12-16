import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { adminRequest, csvFile, type E2ELoginSession, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// The bogus provider account holds a Visa ending in 1111 for every customer,
// under ids built from the customer's database id, which only Ruby can read.
// `signedUpLate` dates the provider customer a day before the Spree account,
// as when a stranger registers under a provider customer's email.
function seedCustomer({ signedUpLate = false } = {}) {
  const stamp = `${Date.now()}-${Math.floor(Math.random() * 1000)}`
  const metadata = signedUpLate ? "{ 'bogus_provider_created_at' => 1.day.ago.iso8601 }" : '{}'
  return JSON.parse(
    runRailsBootstrap(
      `
      customer = Spree.customer_class.create!(email: 'e2e-saved-cards-${stamp}@example.com', password: 'spree123', password_confirmation: 'spree123', metadata: ${metadata})
      puts({ id: customer.prefixed_id, database_id: customer.id, email: customer.email }.to_json)
    `,
      railsEnv,
    ),
  ) as { id: string; database_id: number; email: string }
}

async function seedBogusMethod(page: Page, creds: E2ELoginSession, name: string) {
  return adminRequest<{ id: string }>(page, creds, 'post', '/payment_methods', {
    type: 'bogus',
    name,
    active: true,
    storefront_visible: false,
  })
}

function savedCardsCard(page: Page) {
  return page
    .getByRole('dialog')
    .locator('[data-slot="card"]')
    .filter({ hasText: /card numbers never pass through spree/i })
}

async function expectLinkedCard(page: Page, storeId: string, customerId: string, method: string) {
  await page.goto(`/${storeId}/customers/${customerId}`)
  const rows = page
    .locator('[data-slot="section"]')
    .filter({ has: page.getByRole('heading', { name: /saved payment methods/i }) })
    .getByTestId('customer-payment-method-row')
  await expect(rows.filter({ hasText: 'Visa •••• 1111' })).toContainText(method, {
    timeout: 15_000,
  })
}

test.describe('saved cards', () => {
  test("links customers to the cards saved at the method's provider account", async ({ page }) => {
    test.setTimeout(120_000)
    const customer = seedCustomer()
    const late = seedCustomer({ signedUpLate: true })
    const creds = await login(page)
    const name = `E2E Saved Cards ${Date.now()}`
    const method = await seedBogusMethod(page, creds, name)

    await page.goto(`/${creds.store_id}/settings/payment-methods?edit=${method.id}`)
    const card = savedCardsCard(page)
    await expect(card).toBeVisible({ timeout: 15_000 })
    await card.getByRole('button', { name: /^link saved cards$/i }).click()

    const report = card.getByTestId('saved-card-sync-report')
    await expect(report).toContainText('Completed', { timeout: 60_000 })
    await expect(report).toContainText(/linked [1-9]\d* cards/i)
    await expect(report).toContainText(/signed up after the provider customer was created/i)

    // Spree never confirmed the late account owns the email, so it gets no card.
    const runs = await adminRequest<{
      data: { unmatched_customers: { profile_id: string; reason: string }[] }[]
    }>(page, creds, 'get', `/payment_methods/${method.id}/saved_card_syncs`)
    expect(runs.data[0].unmatched_customers).toContainEqual(
      expect.objectContaining({
        profile_id: `BGS-CUS-${late.database_id}`,
        reason: 'unverified_account',
      }),
    )

    await expectLinkedCard(page, creds.store_id, customer.id, name)
  })

  test('refuses a file that holds a card number', async ({ page }) => {
    const creds = await login(page)
    const method = await seedBogusMethod(page, creds, `E2E Saved Cards Refused ${Date.now()}`)

    await page.goto(`/${creds.store_id}/settings/payment-methods?edit=${method.id}`)
    const card = savedCardsCard(page)
    await expect(card).toBeVisible({ timeout: 15_000 })
    await card.getByRole('button', { name: /^import saved cards$/i }).click()

    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'email,customer_profile_id,payment_profile_id,notes',
          'jane@example.com,BGS-CUS-1,BGS-CARD-1,old card 4111 1111 1111 1111',
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText(/spree never stores card data/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('Map columns')).not.toBeVisible()
  })

  test('imports saved cards from a file, confirming each with the provider', async ({ page }) => {
    test.setTimeout(180_000)
    const customer = seedCustomer()
    const other = seedCustomer()
    const creds = await login(page)
    const name = `E2E Saved Cards Import ${Date.now()}`
    const method = await seedBogusMethod(page, creds, name)

    await page.goto(`/${creds.store_id}/settings/payment-methods?edit=${method.id}`)
    const card = savedCardsCard(page)
    await expect(card).toBeVisible({ timeout: 15_000 })
    await card.getByRole('button', { name: /^import saved cards$/i }).click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()

    // The second row names another customer's card: the provider does not
    // confirm it for this email, so it fails and links nothing.
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'email,customer_profile_id,payment_profile_id',
          `${customer.email},BGS-CUS-${customer.database_id},BGS-CARD-${customer.database_id}`,
          `${customer.email},BGS-CUS-${other.database_id},BGS-CARD-${other.database_id}`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await page.getByRole('button', { name: /start import/i }).click()
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/1 failed/i).first()).toBeVisible()

    await expectLinkedCard(page, creds.store_id, customer.id, name)
  })
})
