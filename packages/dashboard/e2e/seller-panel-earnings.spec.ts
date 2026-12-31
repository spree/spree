import { expect, type Page, test } from '@playwright/test'
import {
  FIXTURE_LEDGER_ENGRAVED_PRODUCT,
  FIXTURE_LEDGER_ENGRAVING,
  FIXTURE_LEDGER_GIFT_MESSAGE,
  FIXTURE_LEDGER_INTERNAL_NOTE,
  FIXTURE_LEDGER_STREET,
  section,
  sellerLogin,
} from './helpers'

// The seeded ledger seller has one placed order, one settled earning of
// $120.00 against it, and payouts of $120.00 and $75.00 (see global-setup.ts).
// These screens are read-only, so nothing here changes what another spec reads.

async function openSection(page: Page, link: RegExp, heading: RegExp) {
  await page.getByRole('link', { name: link }).first().click()
  await expect(page.getByRole('heading', { name: heading, level: 1 })).toBeVisible({
    timeout: 15_000,
  })
}

// Opens the seeded order from the list. Other specs give this seller orders of
// their own, so its number is read from the $120.00 sale it earned.
async function openSeededOrder(page: Page) {
  await openSection(page, /^earnings$/i, /^earnings$/i)
  const sale = page.getByRole('row').filter({ hasText: /sale/i }).filter({ hasText: '$120.00' })
  const link = sale.first().getByRole('link', { name: /^R\d+$/ })
  await expect(link).toBeVisible({ timeout: 15_000 })
  const number = ((await link.textContent()) ?? '').trim()

  await openSection(page, /^orders$/i, /^orders$/i)
  await page.getByRole('button', { name: number }).first().click({ timeout: 15_000 })
  await expect(page.getByRole('heading', { name: number, level: 1 })).toBeVisible({
    timeout: 15_000,
  })
}

test.describe('seller panel — orders and earnings', () => {
  test('lists the seller’s order and opens it with what it earned', async ({ page }) => {
    await sellerLogin(page)
    await openSeededOrder(page)

    const earnings = section(page, /^what you earned$/i)
    await expect(earnings.getByText('$120.00').first()).toBeVisible()
    await expect(earnings.getByRole('link', { name: /view payout/i })).toBeVisible()
  })

  test('lays an order out as the dashboard does', async ({ page }) => {
    await sellerLogin(page)
    await openSeededOrder(page)

    // The totals close the payments section, the seller's fee included.
    const totals = section(page, /^payments$/i).getByTestId('order-totals')
    await expect(totals.getByText(/^outstanding balance$/i)).toBeVisible({ timeout: 15_000 })
    await expect(totals.getByText(/^total marketplace fee$/i)).toBeVisible()

    // A note is offered until the order has one, then has a card of its own.
    await page.getByRole('button', { name: /^internal note$/i }).click()
    await expect(page.getByRole('textbox', { name: /^internal note$/i })).toBeVisible()
    await page.getByRole('button', { name: /^cancel$/i }).click()
    await expect(page.getByRole('button', { name: /^internal note$/i })).toBeVisible()

    // Billed where it ships, so the address is written out once.
    await expect(page.getByText(/^same as shipping address$/i)).toBeVisible()
    await expect(page.getByText(FIXTURE_LEDGER_STREET)).toHaveCount(1)
    await expect(page.getByText(FIXTURE_LEDGER_STREET)).toBeVisible()
  })

  test('shows what the buyer filled in at checkout, and nothing admin-only', async ({ page }) => {
    await sellerLogin(page)
    await openSeededOrder(page)

    const details = page
      .locator('[data-slot="card"]')
      .filter({ has: page.getByText(/^checkout details$/i) })
    await expect(details.getByText(/^gift message$/i)).toBeVisible({ timeout: 15_000 })
    await expect(details.getByText(FIXTURE_LEDGER_GIFT_MESSAGE)).toBeVisible()
    await expect(page.getByText(FIXTURE_LEDGER_INTERNAL_NOTE)).toHaveCount(0)
    // Read-only: the buyer's answers are not the seller's to edit.
    await expect(details.getByRole('button')).toHaveCount(0)
  })

  test('shows what the buyer wrote on a line under it, read-only', async ({ page }) => {
    await sellerLogin(page)
    await openSeededOrder(page)

    const parcel = page
      .locator('[data-slot="card"]')
      .filter({ has: page.getByText(FIXTURE_LEDGER_ENGRAVED_PRODUCT) })
    await expect(parcel.getByText('Engraving:')).toBeVisible({ timeout: 15_000 })
    await expect(parcel.getByText(FIXTURE_LEDGER_ENGRAVING)).toBeVisible()
    await expect(parcel.getByRole('button', { name: /edit details/i })).toHaveCount(0)
  })

  test('shows the balance and the sale behind it', async ({ page }) => {
    await sellerLogin(page)
    await openSection(page, /^earnings$/i, /^earnings$/i)

    await expect(page.getByText(/owed to you \(usd\)/i)).toBeVisible({ timeout: 15_000 })
    const earned = page.getByRole('term').filter({ hasText: /^earned$/i })
    await expect(earned.locator('xpath=following-sibling::dd[1]')).toHaveText('$120.00')
    const sale = page.getByRole('row').filter({ hasText: /sale/i }).filter({ hasText: '$120.00' })
    await expect(sale.first()).toBeVisible({ timeout: 15_000 })
    // The order cell links to the sale, the same as on the operator's side.
    await sale
      .first()
      .getByRole('link', { name: /^R\d+$/ })
      .click()
    await expect(page).toHaveURL(/\/orders\/or_/, { timeout: 15_000 })
  })

  test('lists payouts and opens one to see the earnings it covers', async ({ page }) => {
    await sellerLogin(page)
    await openSection(page, /^payouts$/i, /^payouts$/i)

    const payout = page.getByRole('row').filter({ hasText: '$120.00' }).first()
    await expect(payout).toBeVisible({ timeout: 15_000 })
    await payout.getByRole('button').first().click()

    await expect(page).toHaveURL(/\/payouts\/[a-z]+_/, { timeout: 15_000 })
    await expect(page.getByText(/covers 1 earning/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('link', { name: /^R\d+$/ }).first()).toBeVisible()
  })
})
