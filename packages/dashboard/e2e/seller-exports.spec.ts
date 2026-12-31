import { readFileSync } from 'node:fs'
import { expect, test } from '@playwright/test'
import {
  FIXTURE_LEDGER_GIFT_MESSAGE,
  FIXTURE_LEDGER_INTERNAL_NOTE,
  FIXTURE_SELLER_PASSWORD,
  FIXTURE_SELLER_USER_EMAIL,
  sellerLogin,
} from './helpers'

test.describe('seller panel — exports', () => {
  // A seller's order file carries what their order page shows: the gift
  // message the buyer wrote, never the buyer's email, how they paid the
  // marketplace or the operator's internal fields.
  test('exports orders without the columns the seller cannot see', async ({ page }) => {
    test.setTimeout(120_000)

    const home = await sellerLogin(page)
    await page.goto(`${home}/orders`)

    await page.getByRole('button', { name: /^export$/i }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByText('All records', { exact: true }).click()
    const download = page.waitForEvent('download', { timeout: 90_000 })
    const created = page.waitForResponse(
      (res) => res.request().method() === 'POST' && res.url().endsWith('/seller/exports'),
    )
    await dialog.getByRole('button', { name: /^export$/i }).click()
    const { id } = await (await created).json()
    const file = await download

    const body = readFileSync((await file.path()) as string, 'utf8')
    const headers = body.split(/\r?\n/)[0]
    expect(headers).toContain('Number')
    expect(headers).toContain('custom_field.e2e_checkout.gift_message')
    expect(body).toContain(FIXTURE_LEDGER_GIFT_MESSAGE)
    for (const withheld of [
      'Email',
      'Discount Code',
      'Store Credit amount',
      'Payment Type Used',
      'Cancelled by',
    ]) {
      expect(headers.split(',')).not.toContain(withheld)
    }
    expect(headers).not.toContain('e2e_internal')
    expect(body).not.toContain(FIXTURE_LEDGER_INTERNAL_NOTE)

    // The link in the export email brings the seller back to the same file.
    const linked = page.waitForEvent('download')
    await page.goto(`${home}?export=${id}`)
    expect((await linked).suggestedFilename()).toBe(file.suggestedFilename())
    await expect(page).not.toHaveURL(/export=/)

    // The same link opened signed out downloads it after sign-in.
    await page.context().clearCookies()
    await page.goto(`${home}?export=${id}`)
    await page.getByLabel(/email/i).fill(FIXTURE_SELLER_USER_EMAIL)
    await page.getByLabel(/^password$/i).fill(FIXTURE_SELLER_PASSWORD)
    const afterSignIn = page.waitForEvent('download')
    await page.getByRole('button', { name: /^sign in$/i }).click()
    expect((await afterSignIn).suggestedFilename()).toBe(file.suggestedFilename())
  })
})
