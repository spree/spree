import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import {
  FIXTURE_LEDGER_CONTESTED_AMOUNT,
  FIXTURE_LEDGER_HELD_REFERENCE,
  FIXTURE_LEDGER_OWED_AMOUNT,
  FIXTURE_LEDGER_PAYOUT_AMOUNT,
  FIXTURE_LEDGER_SELLER,
  FIXTURE_LEDGER_UNPAYABLE_AMOUNT,
  login,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const TRANSFERS_PATH = (storeId: string) => `/${storeId}/sellers/transfers`
const PAYOUTS_PATH = (storeId: string) => `/${storeId}/sellers/payouts`

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// The refused-reference spec completes this payout, so every attempt, a CI
// retry included, puts it back to owed first.
function resetContestedPayout() {
  runRailsBootstrap(
    `
    payout = Spree::SellerPayout.joins(:seller).
      find_by!(spree_sellers: { name: '${FIXTURE_LEDGER_SELLER}' }, amount: ${FIXTURE_LEDGER_CONTESTED_AMOUNT})
    payout.update_columns(status: 'pending', reference: nil)
    puts({ id: payout.id }.to_json)
    `,
    railsEnv,
  )
}

test.describe('seller ledger', () => {
  test('lists what a seller earned', async ({ page }) => {
    const creds = await login(page)
    await page.goto(TRANSFERS_PATH(creds.store_id))

    await expect(page.getByRole('link', { name: FIXTURE_LEDGER_SELLER })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('$120.00').first()).toBeVisible()
  })

  // A seller checking a figure wants the sale behind it, so the order cell is
  // a link rather than text. The same column exists on both panels.
  test('links an earning to the order that produced it', async ({ page }) => {
    const creds = await login(page)
    await page.goto(TRANSFERS_PATH(creds.store_id))

    const orderLink = page
      .getByRole('row')
      .filter({ hasText: FIXTURE_LEDGER_SELLER })
      .getByRole('link', { name: /^R\d+$/ })
      .first()
    await expect(orderLink).toBeVisible({ timeout: 15_000 })

    await orderLink.click()

    await expect(page).toHaveURL(/\/orders\/or_/, { timeout: 15_000 })
  })

  // The queue an operator works on payout day: the built-in provider records
  // what to send and waits to be told the bank transfer went out.
  test('marks a payout as paid, with the reference it went out under', async ({ page }) => {
    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    // Its own payout, so completing it cannot change what another spec reads.
    const owed = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_OWED_AMOUNT).toFixed(2)}` })
    await expect(owed).toBeVisible({ timeout: 15_000 })

    const reference = `BACS-${Date.now()}`
    await owed.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /mark as paid/i }).click()

    await expect(page.getByRole('heading', { name: /mark this payout as paid/i })).toBeVisible()
    await page.getByLabel(/reference/i).fill(reference)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /mark as paid/i })
      .click()

    await expect(page.getByText(reference)).toBeVisible({ timeout: 15_000 })
    await expect(owed.getByText(/completed/i)).toBeVisible({ timeout: 15_000 })
  })

  // A reference names one settlement. Reusing one another payout holds is
  // refused, and the operator must be told so rather than see it as paid.
  test('refuses a reference another payout already holds, then takes a corrected one', async ({
    page,
  }) => {
    resetContestedPayout()
    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    const contested = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_CONTESTED_AMOUNT).toFixed(2)}` })
    await expect(contested).toBeVisible({ timeout: 15_000 })

    await contested.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /mark as paid/i }).click()

    const dialog = page.getByRole('dialog')
    await dialog.getByLabel(/reference/i).fill(FIXTURE_LEDGER_HELD_REFERENCE)
    await dialog.getByRole('button', { name: /mark as paid/i }).click()

    await expect(
      page.getByText(`${FIXTURE_LEDGER_HELD_REFERENCE} already belongs to another payout`),
    ).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText('Payout marked as paid')).toHaveCount(0)
    // The modal makes the table behind it inert, so the row cannot be read
    // here; the corrected reference completing it below shows it stayed owed.
    await expect(dialog).toBeVisible()

    const corrected = `BACS-${Date.now()}`
    await dialog.getByLabel(/reference/i).fill(corrected)
    await dialog.getByRole('button', { name: /mark as paid/i }).click()

    await expect(page.getByText('Payout marked as paid')).toBeVisible({ timeout: 15_000 })
    await expect(dialog).toBeHidden()
    await expect(contested.getByText(/completed/i)).toBeVisible({ timeout: 15_000 })
  })

  // A payout that failed after the page loaded can no longer be paid. The
  // refusal is stubbed: only a provider's webhook fails a payout, and an E2E
  // run cannot reach one.
  test('says so and closes the dialog when the payout can no longer be paid', async ({ page }) => {
    const refusal = "This payout's status is failed, so it cannot be marked as paid."
    await page.route(/\/api\/v3\/admin\/seller_payouts\/[^/]+\/complete$/, (route) =>
      route.fulfill({
        status: 422,
        json: {
          error: {
            code: 'validation_error',
            message: refusal,
            details: { base: [{ code: 'cannot_complete', message: refusal }] },
          },
        },
      }),
    )

    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    const unpayable = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_UNPAYABLE_AMOUNT).toFixed(2)}` })
    await expect(unpayable).toBeVisible({ timeout: 15_000 })

    await unpayable.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /mark as paid/i }).click()

    const dialog = page.getByRole('dialog')
    await dialog.getByRole('button', { name: /mark as paid/i }).click()

    await expect(page.getByText(refusal)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText('Payout marked as paid')).toHaveCount(0)
    await expect(dialog).toBeHidden()
  })

  // The itemisation is what makes a settlement auditable — a figure on a bank
  // statement has to trace back to the sales behind it.
  test('a payout itemises the earnings it covers', async ({ page }) => {
    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    // The settled payout, picked by its amount: the seller has more than one
    // row here, so the seller name alone names both.
    const row = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_PAYOUT_AMOUNT).toFixed(2)}` })
    await expect(row).toBeVisible({ timeout: 15_000 })

    // The date cell is the payout's own link; the seller cell goes to the
    // seller. Both live on the row, so this picks the one under test.
    await row.locator('[data-payout-id]').first().click()

    await expect(page.getByText(/covers 1 earning/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('heading', { name: '$120.00' })).toBeVisible()
  })
})
