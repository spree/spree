import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  createShippedOrder,
  FIXTURE_PROMO_PRODUCT,
  FIXTURE_TRANSFER_SKU,
  login,
  saveCustomFieldInRecordSheet,
  seedRecord,
  withCustomFieldDefinition,
} from './helpers'

type ShippedUnit = { id: string; line_item_id: string }

/** One of the order page's cards, found by its title. */
function card(page: Page, title: RegExp) {
  return page
    .locator('[data-slot="section"]')
    .filter({ has: page.getByRole('heading', { name: title }) })
    .first()
}

/** What the order offers while it has no return, exchange or claim. */
function postSaleActions(page: Page) {
  return page.getByTestId('order-post-sale-actions')
}

/** Picks an action from a return or claim's own menu. */
async function recordAction(page: Page, section: RegExp, action: RegExp) {
  await card(page, section)
    .getByRole('button', { name: /^actions$/i })
    .click()
  await page.getByRole('menuitem', { name: action }).click()
}

test.describe('post-sale', () => {
  // Creating a paid, shipped order through the API, then walking the return
  // through every state, is more than the default budget allows.
  test.slow()

  test('takes a return from request to refund, and lists it store-wide', async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken)
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const returns = card(page, /^returns/i)
    await postSaleActions(page)
      .getByRole('button', { name: /new return/i })
      .click({ timeout: 15_000 })

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /new return/i })).toBeVisible()
    await dialog.getByRole('spinbutton', { name: new RegExp(FIXTURE_PROMO_PRODUCT) }).fill('1')
    await dialog.locator('#reason-return-reasons').click()
    await page.getByRole('option', { name: 'Damaged/Defective' }).click()
    await dialog.locator('#return-memo').fill('Cracked in transit')
    await dialog.getByRole('button', { name: /new return/i }).click()

    await expect(returns.getByText(/^requested$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^returns/i, /^approve$/i)
    await expect(returns.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^returns/i, /receive items/i)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /receive items/i })
      .click()
    await expect(returns.getByText(/^received$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^returns/i, /^refund$/i)
    await page.locator('#refund-method').click()
    await page.getByRole('option', { name: /store credit/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^refund$/i })
      .click()
    // The status badge, and the footer naming what went back rather than what
    // was owed.
    await expect(
      returns.locator('[data-slot="status-badge"]').filter({ hasText: /^refunded$/i }),
    ).toBeVisible({ timeout: 15_000 })
    await expect(
      returns.locator('[data-slot="card-footer"]').getByText(/^refunded$/i),
    ).toBeVisible()

    // The cross-order list is where the team sees what is still in flight.
    await page.goto(`/${creds.store_id}/returns`)
    await expect(page.getByRole('row').filter({ hasText: order.number })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('receives a return in parts, some units resellable and some not', async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 3)
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const returns = card(page, /^returns/i)
    await postSaleActions(page)
      .getByRole('button', { name: /new return/i })
      .click({ timeout: 15_000 })
    const createDialog = page.getByRole('dialog')
    await createDialog
      .getByRole('spinbutton', { name: new RegExp(FIXTURE_PROMO_PRODUCT) })
      .fill('3')
    await createDialog.getByRole('button', { name: /new return/i }).click()
    await expect(returns.getByText(/^requested$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^returns/i, /^approve$/i)
    await expect(returns.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })

    // One unit arrives first.
    await recordAction(page, /^returns/i, /receive items/i)
    let dialog = page.getByRole('dialog')
    await dialog.getByRole('spinbutton', { name: /^resellable$/i }).fill('1')
    await dialog.getByRole('button', { name: /receive items/i }).click()
    await expect(returns.getByText('1 of 3 received')).toBeVisible({ timeout: 15_000 })

    // The other two later, one of them damaged.
    await recordAction(page, /^returns/i, /receive items/i)
    dialog = page.getByRole('dialog')
    await expect(dialog.getByText('To receive: 2')).toBeVisible()
    await dialog.getByRole('spinbutton', { name: /^resellable$/i }).fill('1')
    await dialog.getByRole('spinbutton', { name: /^not resellable$/i }).fill('1')
    await dialog.getByRole('button', { name: /receive items/i }).click()

    await expect(returns.getByText('3 of 3 received')).toBeVisible({ timeout: 15_000 })
    await expect(returns.getByText('Not resellable: 1')).toBeVisible()

    // Every unit is in, so only the refund is left.
    await returns.getByRole('button', { name: /^actions$/i }).click()
    await expect(page.getByRole('menuitem', { name: /^refund$/i })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: /receive items/i })).toHaveCount(0)
  })

  test('opens a claim for a missing item, denies it, and lists it store-wide', async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 1)
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const claims = card(page, /^claims/i)
    await postSaleActions(page)
      .getByRole('button', { name: /new claim/i })
      .click({ timeout: 15_000 })

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /new claim/i })).toBeVisible()
    await dialog.getByRole('spinbutton', { name: new RegExp(FIXTURE_PROMO_PRODUCT) }).fill('1')
    await dialog.locator('#reason-claim-reasons').click()
    await page.getByRole('option', { name: 'Never arrived' }).click()
    await dialog.getByRole('button', { name: /new claim/i }).click()

    await expect(claims.getByText(/^open$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^claims/i, /^deny$/i)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^deny$/i })
      .click()
    await expect(claims.getByText(/^denied$/i)).toBeVisible({ timeout: 15_000 })

    await page.goto(`/${creds.store_id}/claims`)
    await expect(page.getByRole('row').filter({ hasText: order.number })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('resolves a claim with a refund once the amount is above zero', async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 1)
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const claims = card(page, /^claims/i)
    await postSaleActions(page)
      .getByRole('button', { name: /new claim/i })
      .click({ timeout: 15_000 })
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('spinbutton', { name: new RegExp(FIXTURE_PROMO_PRODUCT) }).fill('1')
    await dialog.locator('#reason-claim-reasons').click()
    await page.getByRole('option', { name: 'Never arrived' }).click()
    await dialog.getByRole('button', { name: /new claim/i }).click()
    await expect(claims.getByText(/^open$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^claims/i, /^approve$/i)
    await expect(claims.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(page, /^claims/i, /^resolve$/i)
    const resolve = page.getByRole('dialog')
    await expect(resolve.getByRole('heading', { name: /^resolve claim$/i })).toBeVisible()
    const amount = resolve.getByLabel(/^refund amount$/i)
    const submit = resolve.getByRole('button', { name: /^resolve$/i })

    await amount.fill('0')
    await expect(submit).toBeDisabled()
    // Typed without the leading zero, as a number field allows.
    await amount.fill('.5')
    await expect(submit).toBeEnabled()
    await submit.click()

    await expect(claims.getByText(/^resolved$/i)).toBeVisible({ timeout: 15_000 })
  })

  // The replacement picker searches every variant, so the refusal is what
  // keeps a product out of a market that may not buy it
  // (docs/plans/6.1-product-market-availability.md).
  test("refuses an exchange for a product the order's market may not buy", async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken)
    const markets = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      creds,
      'get',
      '/markets',
    )
    const locations = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      '/stock_locations',
    )
    const stamp = Date.now()
    const name = `E2E Region Locked ${stamp}`
    await seedRecord(page, creds, '/products', {
      name,
      status: 'active',
      prices: [{ amount: '10.00', currency: 'USD' }],
      market_availability: 'all_except',
      market_ids: [markets.data.find((market) => market.default)?.id],
      variants: [
        {
          options: [],
          sku: `E2E-LOCKED-${stamp}`,
          track_inventory: true,
          stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 5 }],
        },
      ],
    })

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    await postSaleActions(page)
      .getByRole('button', { name: /new exchange/i })
      .click({ timeout: 15_000 })

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /new exchange/i })).toBeVisible()
    await dialog.getByRole('spinbutton').first().fill('1')
    await dialog.getByRole('combobox').first().click()
    await page.getByRole('combobox').last().fill(name)
    await page.getByRole('option', { name: new RegExp(name) }).click()
    await dialog.getByRole('button', { name: /new exchange/i }).click()

    await expect(page.getByText(new RegExp(`${name} is not available`, 'i'))).toBeVisible({
      timeout: 15_000,
    })
    await page.reload()
    await expect(postSaleActions(page).getByRole('button', { name: /new exchange/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(card(page, /^exchanges/i)).toHaveCount(0)
  })

  // Returns, claims and exchanges have no page of their own, so their custom
  // fields open from the record's own menu.
  for (const [record, section, payload] of [
    ['return', /^returns/i, (unit: ShippedUnit) => ({ fulfillment_item_id: unit.id, quantity: 1 })],
    [
      'claim',
      /^claims/i,
      (unit: ShippedUnit) => ({ line_item_id: unit.line_item_id, quantity: 1 }),
    ],
    [
      'exchange',
      /^exchanges/i,
      (unit: ShippedUnit, replacementId: string) => ({
        fulfillment_item_id: unit.id,
        new_variant_id: replacementId,
        quantity: 1,
      }),
    ],
  ] as const) {
    test(`records a custom field on ${record === 'exchange' ? 'an' : 'a'} ${record}`, async ({
      page,
    }) => {
      const creds = await login(page)
      await withCustomFieldDefinition(page, creds, record, async (label) => {
        const order = await createShippedOrder(page, creds.accessToken)
        // Through the API: the dialogs that open these are other tests' subject.
        const fulfillments = await adminRequest<{ data: { fulfillment_items: ShippedUnit[] }[] }>(
          page,
          creds,
          'get',
          `/orders/${order.id}/fulfillments?expand=fulfillment_items`,
        )
        const replacement = await adminRequest<{ data: { id: string }[] }>(
          page,
          creds,
          'get',
          `/variants?q[sku_eq]=${FIXTURE_TRANSFER_SKU}`,
        )
        await adminRequest(page, creds, 'post', `/orders/${order.id}/${record}s`, {
          items: [payload(fulfillments.data[0].fulfillment_items[0], replacement.data[0].id)],
        })
        await page.goto(`/${creds.store_id}/orders/${order.id}`)

        await saveCustomFieldInRecordSheet(
          page,
          () => recordAction(page, section, /^custom fields$/i),
          label,
          `Note on the ${record}`,
        )
      })
    })
  }

  test('lists exchanges store-wide', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/exchanges`)

    await expect(page.getByRole('heading', { name: /^exchanges$/i })).toBeVisible({
      timeout: 15_000,
    })
  })
})
