import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  FIXTURE_PROMO_SKU,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  saveCustomFieldInSheet,
  withCustomFieldDefinition,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const GIFT_CARDS_PATH = (storeId: string) => `/${storeId}/loyalty/gift-cards`
const CTA = /new gift card/i

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

async function createGiftCard(
  page: Page,
  attrs: { amount: string; code?: string; expiresAt?: string },
) {
  await page.getByRole('button', { name: /new gift card/i }).click()
  await expect(page.getByRole('heading', { name: /new gift card/i })).toBeVisible()

  if (attrs.code) await page.locator('#code').fill(attrs.code)
  await page.locator('#amount').fill(attrs.amount)
  // Note: expires_at is a `<StoreDatePicker>` (button + popover), not a native
  // input — can't be `.fill()`ed. Specs needing an expiry should drive the
  // picker UI instead of passing `expiresAt` here.

  await page.getByRole('button', { name: /create gift card/i }).click()
}

test.describe('gift cards', () => {
  test('lists gift cards', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, GIFT_CARDS_PATH(creds.store_id), CTA)
  })

  test('creates a gift card with an auto-generated code', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, GIFT_CARDS_PATH(creds.store_id), CTA)

    // Per-test unique amount so leftover rows from earlier tests don't
    // satisfy this assertion accidentally (suite is serial — see CLAUDE.md).
    const cents = (Date.now() % 9000) + 100
    const amount = (cents / 100).toFixed(2)
    await createGiftCard(page, { amount })

    // Auto-generated code is uppercase hex; just confirm a row with the
    // freshly-issued amount appears in the table.
    const re = new RegExp(`\\$${amount.replace('.', '\\.')}`)
    await expect(page.getByText(re).first()).toBeVisible({ timeout: 15_000 })
  })

  test('creates a gift card with a custom code and edits it', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, GIFT_CARDS_PATH(creds.store_id), CTA)

    const code = `E2E${Date.now().toString().slice(-6)}`
    await createGiftCard(page, { amount: '50.00', code })

    await expect(rowButton(page, code)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, code).click()
    await expect(page.getByRole('heading', { name: code })).toBeVisible({ timeout: 15_000 })

    await page.locator('#amount').fill('75.00')
    await page.getByRole('button', { name: /^save$/i }).click()

    // Reopen the row to verify the new amount stuck.
    await expect(page.getByText(/\$75\.00/).first()).toBeVisible({ timeout: 15_000 })
  })

  test('bulk-issues a batch when quantity > 1', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, GIFT_CARDS_PATH(creds.store_id), CTA)

    const prefix = `E2EB${Date.now().toString().slice(-6)}`

    await page.getByRole('button', { name: /new gift card/i }).click()
    await expect(page.getByRole('heading', { name: /new gift card/i })).toBeVisible()

    // Quantity > 1 flips the sheet into batch mode — the Code field
    // relabels to Prefix and the customer picker disappears.
    await page.locator('#quantity').fill('3')
    await expect(page.getByText(/^prefix$/i).first()).toBeVisible()
    await page.locator('#code').fill(prefix)
    await page.locator('#amount').fill('20.00')

    await page.getByRole('button', { name: /create 3 gift cards/i }).click()

    // Three cards generated with the prefix should now be in the list.
    await expect(page.getByText(new RegExp(prefix, 'i')).first()).toBeVisible({ timeout: 15_000 })
  })

  test('deletes a gift card', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, GIFT_CARDS_PATH(creds.store_id), CTA)

    const code = `E2EDEL${Date.now().toString().slice(-6)}`
    await createGiftCard(page, { amount: '10.00', code })
    await expect(rowButton(page, code)).toBeVisible({ timeout: 15_000 })

    // Delete now lives on the row-action kebab.
    await openRowMenu(page, code)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete gift card\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, code)).toHaveCount(0, { timeout: 15_000 })
  })

  // Gift cards used to live under Promotions; bookmarks to the old address
  // must keep working, filters included.
  test('the old promotions address opens the gift cards list', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/promotions/gift-cards?new=true`)

    await expect(page).toHaveURL(new RegExp(`${GIFT_CARDS_PATH(creds.store_id)}\\?new=true`), {
      timeout: 15_000,
    })
    await expect(page.getByRole('heading', { name: /new gift card/i })).toBeVisible()
  })

  // A card applied to a cart has part of its balance spent while it is
  // still active, so its edit sheet stays open; the amount is then locked.
  test('refuses to change the amount of a card that has been used', async ({ page }) => {
    const creds = await login(page)
    const giftCard = await adminRequest<{ id: string }>(page, creds, 'post', '/gift_cards', {
      amount: '100.00',
      currency: 'USD',
      code: `E2EUSED${Date.now().toString().slice(-6)}`,
    })
    runRailsBootstrap(
      `Spree::GiftCard.find_by_prefix_id!('${giftCard.id}').update_columns(amount_used: 44)
      puts({ ok: true }.to_json)`,
      railsEnv,
    )

    await page.goto(`${GIFT_CARDS_PATH(creds.store_id)}?edit=${giftCard.id}`)
    await expect(page.locator('#amount')).toHaveValue(/^100(\.0+)?$/, { timeout: 15_000 })

    await page.locator('#amount').fill('150.00')
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(
      page.getByText(/can't be changed once the gift card has been used/i).first(),
    ).toBeVisible({ timeout: 15_000 })
    const stored = await adminRequest<{ amount: string; amount_remaining: string }>(
      page,
      creds,
      'get',
      `/gift_cards/${giftCard.id}`,
    )
    expect(stored.amount).toBe('100.00')
    expect(stored.amount_remaining).toBe('56.00')
  })

  test('saves a custom field with the gift card', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'gift_card', async (label) => {
      const giftCard = await adminRequest<{ id: string }>(page, creds, 'post', '/gift_cards', {
        amount: '25.00',
        currency: 'USD',
      })
      const url = `${GIFT_CARDS_PATH(creds.store_id)}?edit=${giftCard.id}`
      await page.goto(url)
      await saveCustomFieldInSheet(page, url, label, 'Holiday batch')
    })
  })

  // Regression (V-3859): the money a cancelled order took from the card came
  // back to the store credit made from it, never to the card itself.
  test('gives the money back to the card when the order it paid for is cancelled', async ({
    page,
  }) => {
    const creds = await login(page)
    const code = `E2ECANCEL${Date.now().toString().slice(-6)}`
    const giftCard = await adminRequest<{ id: string }>(page, creds, 'post', '/gift_cards', {
      amount: '1000.00',
      currency: 'USD',
      code,
    })
    const customers = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/customers?q[email_eq]=${encodeURIComponent(FIXTURE_PROMO_CUSTOMER_EMAIL)}`,
    )
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${encodeURIComponent(FIXTURE_PROMO_SKU)}`,
    )
    const address = {
      first_name: 'Gift',
      last_name: 'Card',
      address1: '1 Main St',
      city: 'Los Angeles',
      country_code: 'US',
      state_code: 'CA',
      postal_code: '90001',
      phone: '5555555555',
    }
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      customer_id: customers.data[0].id,
      items: [{ variant_id: variants.data[0].id, quantity: 1 }],
      shipping_address: address,
      billing_address: address,
    })
    await adminRequest(page, creds, 'post', `/orders/${order.id}/gift_cards`, { code })
    await adminRequest(page, creds, 'patch', `/orders/${order.id}/complete`)

    const spent = await adminRequest<{ amount_used: string }>(
      page,
      creds,
      'get',
      `/gift_cards/${giftCard.id}`,
    )
    expect(spent.amount_used).not.toBe('0.00')

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /cancel order/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^cancel order$/i })
      .click()
    await expect(page.getByText(/^order canceled$/i)).toBeVisible({ timeout: 15_000 })

    const restored = await adminRequest<{
      amount_used: string
      amount_remaining: string
      status: string
    }>(page, creds, 'get', `/gift_cards/${giftCard.id}`)
    expect(restored.amount_used).toBe('0.00')
    expect(restored.amount_remaining).toBe('1000.00')
    expect(restored.status).toBe('active')
  })
})
