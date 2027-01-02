import * as path from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, type Page, test } from '@playwright/test'
import { formatMoney, subtractMoney } from '@spree/core'
import { formatInTimeZone } from 'date-fns-tz'
import {
  addNewOrderItem,
  adminRequest,
  createPlacedOrder,
  deleteSeededRecords,
  type E2ELoginSession,
  FIXTURE_BOGUS_CAPTURE_ID,
  FIXTURE_BOGUS_GATEWAY,
  FIXTURE_BOGUS_ORDER_EMAIL,
  FIXTURE_BOGUS_TRANSACTION_ID,
  FIXTURE_POSTAL_ONLY_ORDER_EMAIL,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  FIXTURE_PROMO_PRODUCT,
  FIXTURE_PROMO_SKU,
  fillAddressForm,
  login,
  section,
  seedRecord,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

// A PNG is in the PO document allowlist, so the shared fixture works and no
// new binary ships with the suite.
const FIXTURE_PO_DOCUMENT = path.join(
  path.dirname(fileURLToPath(import.meta.url)),
  'fixtures/test-image.png',
)

const RAILS_ENV = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${path.resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const ORDERS_PATH = (storeId: string) => `/${storeId}/orders`
const DRAFTS_PATH = (storeId: string) => `/${storeId}/orders/drafts`
const NEW_ORDER_PATH = (storeId: string) => `/${storeId}/orders/new`
const CTA = /new order/i

// Both orders/ and orders/drafts wrap the CTA in <Button asChild><Link/></Button>,
// so the rendered DOM element is an <a> — getByRole('link') matches it.
async function gotoOrdersIndex(page: Page, path: string) {
  await page.goto(path)
  await expect(page.getByRole('link', { name: CTA })).toBeVisible({ timeout: 15_000 })
}

/** The purchase order part of the customer card. */
function purchaseOrderSection(page: Page) {
  return page
    .locator('section')
    .filter({ has: page.getByRole('heading', { level: 3, name: /^purchase order$/i }) })
}

test.describe('orders', () => {
  test('lists completed orders with the New Order CTA', async ({ page }) => {
    const creds = await login(page)
    await gotoOrdersIndex(page, ORDERS_PATH(creds.store_id))
  })

  test('New Order CTA on the orders list navigates to the new-order page', async ({ page }) => {
    const creds = await login(page)
    await gotoOrdersIndex(page, ORDERS_PATH(creds.store_id))

    await page.getByRole('link', { name: CTA }).click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/new$`), { timeout: 15_000 })
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible()
  })

  test('filters by a date range picked on the calendar', async ({ page }) => {
    const creds = await login(page)
    await gotoOrdersIndex(page, ORDERS_PATH(creds.store_id))
    const trigger = page.getByRole('button', { name: /^date/i })

    // A preset applies at once and shows as the trigger's value.
    await trigger.click()
    await page.getByRole('button', { name: /^last 30 days$/i }).click()
    await expect(trigger).toContainText(/last 30 days/i)

    // A range picked last month leaves out every order placed by this run.
    await trigger.click()
    const lastMonth = page.getByRole('grid').first()
    await lastMonth.getByRole('button', { name: /\b10(st|nd|rd|th)\b/ }).click()
    // The second day completes the range and applies it, like a preset.
    await lastMonth.getByRole('button', { name: /\b12(st|nd|rd|th)\b/ }).click()
    await expect(trigger).toContainText(/10 – \w+ 12/)
    await expect(page.getByText(/no orders found/i)).toBeVisible({ timeout: 15_000 })

    await trigger.click()
    await page.getByRole('button', { name: /^any date$/i }).click()
    await expect(trigger).toContainText(/any date/i)
    await expect(page.getByText(/no orders found/i)).toBeHidden({ timeout: 15_000 })
  })
})

test.describe('draft orders', () => {
  test('lists drafts with the New Order CTA', async ({ page }) => {
    const creds = await login(page)
    await gotoOrdersIndex(page, DRAFTS_PATH(creds.store_id))
  })

  // Regression: the drafts page rendered the CTA as a bare <Button> with no
  // <Link>, so clicking did nothing. Confirms the navigation now matches the
  // completed-orders list.
  test('New Order CTA on the drafts list navigates to the new-order page', async ({ page }) => {
    const creds = await login(page)
    await gotoOrdersIndex(page, DRAFTS_PATH(creds.store_id))

    await page.getByRole('link', { name: CTA }).click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/new$`), { timeout: 15_000 })
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible()
  })
})

async function fillNewOrderForm(page: Page, email: string) {
  // Skip the customer combobox and use the email-only path — the form
  // accepts either, and an email-only payload is the minimum the backend
  // service needs (no addresses required for a draft).
  await page.locator('#order-email').fill(email)

  await addNewOrderItem(page, FIXTURE_PROMO_PRODUCT)
}

test.describe('new order', () => {
  test('lists items like the edit screen, from an empty state', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await expect(page.getByText(/^no items yet$/i)).toBeVisible()

    await addNewOrderItem(page, FIXTURE_PROMO_PRODUCT)

    const quantity = page.getByRole('spinbutton', {
      name: new RegExp(`^quantity of ${FIXTURE_PROMO_PRODUCT}`, 'i'),
    })
    await expect(quantity).toHaveValue('1')
    // Picking the same product again adds to its row rather than a second one.
    await addNewOrderItem(page, FIXTURE_PROMO_PRODUCT)
    await expect(quantity).toHaveValue('2')

    await page
      .getByRole('button', { name: new RegExp(`^remove ${FIXTURE_PROMO_PRODUCT}`, 'i') })
      .click()
    await expect(page.getByText(/^no items yet$/i)).toBeVisible()
  })

  test('creates a draft order with email + variant and lands on the detail page', async ({
    page,
  }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    const email = `e2e-order-${Date.now()}@example.com`
    await fillNewOrderForm(page, email)

    // Submit button shares the "New Order" label with the back-button on the
    // sidebar; scope by type=submit so the locator is unambiguous.
    await page.locator('button[type="submit"]').click()

    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })
    // The main column's plugin slot, filled by src/testing/slot-probes.tsx.
    await expect(page.getByText('Slot probe: order.form_main')).toBeVisible()
  })

  test('picking a market switches the currency and locale to that market', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await page.locator('#order-market').click()
    await page.getByRole('option', { name: 'Europe' }).click()

    await expect(page.locator('#order-currency')).toContainText('EUR')
    await expect(page.locator('#order-currency')).toBeDisabled()
    await expect(page.locator('#order-locale')).toContainText('DE')
  })

  test('asks before a market change removes the picked items', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-context-${Date.now()}@example.com`)
    // Anchored: the quantity and remove cells name the product too.
    const itemRow = page.getByRole('cell', { name: new RegExp(`^${FIXTURE_PROMO_PRODUCT}`, 'i') })
    await expect(itemRow).toBeVisible()

    await page.locator('#order-market').click()
    await page.getByRole('option', { name: 'Europe' }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('button', { name: /cancel/i }).click()
    await expect(itemRow).toBeVisible()
    await expect(page.locator('#order-currency')).not.toContainText('EUR')

    await page.locator('#order-market').click()
    await page.getByRole('option', { name: 'Europe' }).click()
    await dialog.getByRole('button', { name: /change and remove items/i }).click()
    await expect(itemRow).toBeHidden()
    await expect(page.locator('#order-currency')).toContainText('EUR')
  })

  // The motivating case for this form: a purchase order arrives by email and
  // the merchant keys the order in, reference and paperwork together.
  test('carries a PO number and its document onto the created order', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    const email = `e2e-po-${Date.now()}@example.com`
    const poNumber = `PO-${Date.now()}`
    await fillNewOrderForm(page, email)

    await page.locator('#po-number').fill(poNumber)
    await page.locator('input[type="file"]').setInputFiles(FIXTURE_PO_DOCUMENT)

    // Wait for the upload itself, not for the filename — the field shows the
    // name the moment the file is picked, while the signed id it saves does
    // not exist until the upload resolves. Submit is disabled meanwhile, so
    // the button coming back is the real signal.
    const submit = page.locator('button[type="submit"]')
    await expect(page.getByText(/uploading/i)).toBeHidden({ timeout: 30_000 })
    await expect(submit).toBeEnabled({ timeout: 30_000 })

    await submit.click()

    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const poSection = purchaseOrderSection(page)
    await expect(poSection.getByText(poNumber)).toBeVisible({ timeout: 15_000 })
    await expect(poSection.getByRole('button', { name: /test-image\.png/i })).toBeVisible()
  })

  test('asks before resending the order confirmation, naming the address', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { ship: false })
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /resend confirmation/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(
      dialog.getByRole('heading', {
        name: `Resend the order confirmation to ${FIXTURE_PROMO_CUSTOMER_EMAIL}?`,
      }),
    ).toBeVisible()
    await dialog.getByRole('button', { name: /^send$/i }).click()
    await expect(page.getByText(/^confirmation sent$/i).first()).toBeVisible({ timeout: 15_000 })
  })

  test('always shows the purchase order in the customer card', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { ship: false })
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const poSection = page
      .locator('[data-slot="card"]')
      .filter({ has: page.getByText(/^customer$/i) })
      .locator(purchaseOrderSection(page))
    await expect(poSection.getByText(/^none$/i)).toBeVisible({ timeout: 15_000 })

    const poNumber = `PO-${Date.now()}`
    await poSection.getByRole('button', { name: /^edit: purchase order$/i }).click()
    await poSection.getByRole('textbox').fill(poNumber)
    await poSection.getByRole('button', { name: /^save$/i }).click()
    await expect(poSection.getByText(poNumber)).toBeVisible({ timeout: 15_000 })
  })

  // The picker's file input is visually hidden; clicking the drop zone focuses
  // it, and an input placed outside the field scrolled the page's fixed layout.
  test('opens the purchase order file picker without shifting the page', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { ship: false })
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const poSection = purchaseOrderSection(page)
    await poSection.getByRole('button', { name: /^edit: purchase order$/i }).click()
    const browse = poSection.getByText(/browse files/i)
    await browse.scrollIntoViewIfNeeded()
    const scrollTop = () => page.locator('main').evaluate((main) => main.scrollTop)
    const before = await scrollTop()
    const chooser = page.waitForEvent('filechooser')
    await browse.click()
    await chooser

    expect(await scrollTop()).toBe(before)
  })

  // A division buys for itself but ships to the sites it inherits, so the
  // picker offers its parent's address and the order keeps it.
  test("ships an order for a division to its parent company's address", async ({ page }) => {
    const creds = await login(page)
    const stamp = Date.now()
    const street = `${stamp} Harbor Road`
    const parent = await adminRequest<{ id: string }>(page, creds, 'post', '/companies', {
      name: `E2E Group ${stamp}`,
    })
    await adminRequest(page, creds, 'post', `/companies/${parent.id}/addresses`, {
      label: 'Headquarters',
      first_name: 'Dana',
      last_name: 'Reyes',
      address1: street,
      city: 'Los Angeles',
      postal_code: '90001',
      country_code: 'US',
      state_code: 'CA',
    })
    const divisionName = `E2E Group West ${stamp}`
    await adminRequest(page, creds, 'post', '/companies', {
      name: divisionName,
      kind: 'division',
      parent_id: parent.id,
    })

    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })
    await page.getByPlaceholder(/search companies/i).fill(divisionName)
    await page
      .getByRole('option', { name: new RegExp(divisionName) })
      .first()
      .click()
    await fillNewOrderForm(page, `e2e-division-${stamp}@example.com`)

    await page.getByRole('switch').click()
    await page.locator('#order-shipping-address').click()
    await page.getByRole('option', { name: new RegExp(street) }).click()
    await expect(page.locator('#order-shipping-address')).toContainText(street)

    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })
    await expect(page.getByText(street)).toBeVisible({ timeout: 15_000 })
    // The customer card names the company that is buying.
    await expect(page.getByRole('link', { name: divisionName, exact: true })).toBeVisible()
  })

  test('newly-created draft shows up in the drafts list', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    const email = `e2e-drafts-${Date.now()}@example.com`
    await fillNewOrderForm(page, email)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    // Pull the order number from the H1 (PageHeader renders it as a top-level
    // heading on the order detail page) so we can find the matching row.
    const heading = await page.getByRole('heading', { level: 1 }).first().textContent()
    const numberMatch = heading?.match(/R\d+/)
    expect(numberMatch).toBeTruthy()
    const number = numberMatch?.[0] as string

    await page.goto(DRAFTS_PATH(creds.store_id))
    await expect(page.getByText(`#${number}`)).toBeVisible({ timeout: 15_000 })
  })

  test('deletes a draft order from its actions menu', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    const email = `e2e-draft-delete-${Date.now()}@example.com`
    await fillNewOrderForm(page, email)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const heading = await page.getByRole('heading', { level: 1 }).first().textContent()
    const number = heading?.match(/R\d+/)?.[0] as string
    expect(number).toBeTruthy()

    await page.getByRole('button', { name: /more actions/i }).click()
    await expect(page.getByRole('menuitem', { name: /cancel order/i })).toHaveCount(0)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/drafts`), {
      timeout: 15_000,
    })
    // Wait for the list itself before reading absence, so an empty page mid-load
    // cannot pass for a deleted draft.
    await expect(page.getByRole('link', { name: CTA })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(`#${number}`)).toHaveCount(0)
  })
})

test.describe('order editing', () => {
  // Editing is a detour from the order, so saving hands the merchant back the
  // view that shows what the edit did rather than leaving them on the form.
  test('returns to the order view after saving', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-order-edit-${Date.now()}@example.com`)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const orderUrl = page.url()
    await page.goto(`${orderUrl}/edit`)
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })

    // Changing a quantity is the smallest edit that dirties the form.
    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toBeVisible({ timeout: 15_000 })
    await quantity.fill('2')

    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(page).toHaveURL(orderUrl, { timeout: 15_000 })
  })

  // Saving steps back to the order rather than pushing a copy, so Back from the
  // order leaves it instead of reopening the edit form (#15389).
  test('back after saving an edit leaves the order', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-order-edit-back-${Date.now()}@example.com`)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const orderUrl = page.url()
    await page.goto(orderUrl)
    await page.getByRole('link', { name: /^edit order$/i }).click()
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })
    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toBeVisible({ timeout: 15_000 })
    await quantity.fill('2')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(orderUrl, { timeout: 15_000 })

    await page.getByRole('button', { name: /^back$/i }).click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders(/drafts)?([?].*)?$`), {
      timeout: 15_000,
    })
  })

  // Draft orders take a negotiated unit price: editing it stamps the line
  // manual server-side, and coming back to the form shows the marker with
  // the reset-to-catalog action beside it.
  test('sets a negotiated unit price on a draft order line', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-order-price-${Date.now()}@example.com`)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const orderUrl = page.url()
    await page.goto(`${orderUrl}/edit`)
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })

    const price = page.getByLabel(/unit price for/i).first()
    await expect(price).toBeVisible({ timeout: 15_000 })
    await price.fill('7.20')

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(orderUrl, { timeout: 15_000 })

    await page.goto(`${orderUrl}/edit`)
    await expect(page.getByLabel(/unit price for/i).first()).toHaveValue(/^7\.20?$/, {
      timeout: 15_000,
    })
    await expect(page.getByText(/^negotiated$/i)).toBeVisible()
    await expect(page.getByRole('button', { name: /reset .* to catalog price/i })).toBeVisible()
  })

  // The save replaces the lines when it finishes, so a variant picked during
  // it would be dropped without a word: Mod+S does nothing while the product
  // picker is open.
  test('does not save from the keyboard while the product picker is open', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-order-picker-${Date.now()}@example.com`)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    const editUrl = `${page.url()}/edit`
    await page.goto(editUrl)
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })

    // A dirty form is what the shortcut would otherwise save.
    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toBeVisible({ timeout: 15_000 })
    await quantity.fill('2')

    await page.getByRole('button', { name: /^add product$/i }).click()
    const picker = page.getByRole('dialog', { name: /add line item/i })
    await expect(picker).toBeVisible()

    const updates: string[] = []
    page.on('request', (request) => {
      if (request.method() === 'PATCH' && /\/orders\/or_[^/]+$/.test(request.url())) {
        updates.push(request.url())
      }
    })
    await page.keyboard.press('ControlOrMeta+s')

    // Give a save that should not happen the time it would need to be sent.
    await page.waitForTimeout(1_000)
    expect(updates).toEqual([])
    await expect(picker).toBeVisible()
    await expect(page).toHaveURL(editUrl)
  })
})

// A draft order of 2 × 24.50 and 1 × 18.00 (67.00), on products of its own
// so the names are unique in the order view.
async function seedTwoLineDraftOrder(page: Page, session: E2ELoginSession) {
  const locations = await adminRequest<{ data: { id: string }[] }>(
    page,
    session,
    'get',
    '/stock_locations',
  )
  // A draft order only takes products its channel sells.
  const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
    page,
    session,
    'get',
    '/channels',
  )
  const channelId = channels.data.find((channel) => channel.default)?.id
  const stamp = Date.now()
  const lines = [
    { name: `Kept line ${stamp}`, sku: `E2E-KEPT-${stamp}`, amount: '24.50', quantity: 2 },
    { name: `Removed line ${stamp}`, sku: `E2E-REMOVED-${stamp}`, amount: '18.00', quantity: 1 },
  ]

  const items = []
  for (const line of lines) {
    await seedRecord(page, session, '/products', {
      name: line.name,
      status: 'active',
      prices: [{ amount: line.amount, currency: 'USD' }],
      publications: [{ channel_id: channelId }],
      variants: [
        {
          options: [],
          sku: line.sku,
          track_inventory: true,
          stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 10 }],
        },
      ],
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      session,
      'get',
      `/variants?q[sku_eq]=${line.sku}`,
    )
    items.push({ variant_id: variants.data[0].id, quantity: line.quantity })
  }

  const order = await adminRequest<{ id: string }>(page, session, 'post', '/orders', {
    email: `e2e-remove-line-${stamp}@example.com`,
    items,
  })
  return { orderId: order.id, kept: lines[0].name, removed: lines[1].name }
}

// The order the merchant opens must add up to the lines that are left.
async function expectOnlyKeptLine(page: Page, kept: string, removed: string) {
  await expect(page.getByText(kept)).toBeVisible({ timeout: 15_000 })
  await expect(page.getByText(removed)).toHaveCount(0)

  const summary = page.getByTestId('order-totals')
  await expect(summary.getByText(/^subtotal$/i).locator('..')).toContainText('$49.00')
  await expect(summary.getByText(/^total$/i).locator('..')).toContainText('$49.00')
}

test.describe('removing a draft order line', () => {
  test.afterEach(async ({ page }) => deleteSeededRecords(page))

  test('from the edit screen leaves the totals of the lines that are left', async ({ page }) => {
    const session = await login(page)
    const { orderId, kept, removed } = await seedTwoLineDraftOrder(page, session)

    const orderUrl = `/${session.store_id}/orders/${orderId}`
    await page.goto(`${orderUrl}/edit`)
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })

    await page.getByRole('button', { name: `Remove ${removed}` }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(new RegExp(`${orderUrl}$`), { timeout: 15_000 })

    await expectOnlyKeptLine(page, kept, removed)
  })

  // Connected agents and API clients remove a line on its own, through the
  // item endpoint the dashboard does not use.
  test('through the Admin API leaves the totals of the lines that are left', async ({ page }) => {
    const session = await login(page)
    const { orderId, kept, removed } = await seedTwoLineDraftOrder(page, session)

    const items = await adminRequest<{ data: { id: string; name: string }[] }>(
      page,
      session,
      'get',
      `/orders/${orderId}/items`,
    )
    const line = items.data.find((item) => item.name === removed)
    expect(line, 'the 18.00 line').toBeTruthy()
    await adminRequest(page, session, 'delete', `/orders/${orderId}/items/${line?.id}`)

    await page.goto(`/${session.store_id}/orders/${orderId}`)
    await expectOnlyKeptLine(page, kept, removed)
  })
})

// An order placed with nothing on hand waits on stock. Cancelling it ends the
// wait, so it must stop reading Backorder.
test.describe('cancelling a backordered order', () => {
  test.afterEach(async ({ page }) => deleteSeededRecords(page))

  test('moves its fulfillment status from Backorder to Canceled', async ({ page }) => {
    const session = await login(page)
    const locations = await adminRequest<{ data: { id: string }[] }>(
      page,
      session,
      'get',
      '/stock_locations',
    )
    const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      session,
      'get',
      '/channels',
    )
    const defaultChannel = channels.data.find((channel) => channel.default)
    expect(defaultChannel, 'the store has a default channel').toBeDefined()
    const stamp = Date.now()
    const sku = `E2E-BACKORDER-${stamp}`
    await seedRecord(page, session, '/products', {
      name: `Backordered ${stamp}`,
      status: 'active',
      prices: [{ amount: '10.00', currency: 'USD' }],
      publications: [{ channel_id: defaultChannel?.id }],
      variants: [
        {
          options: [],
          sku,
          track_inventory: true,
          stock_levels: [
            { stock_location_id: locations.data[0].id, count_on_hand: 0, backorderable: true },
          ],
        },
      ],
    })
    const order = await createPlacedOrder(page, session.accessToken, {
      sku,
      quantity: 1,
      ship: false,
    })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    // The header's status badges: payment status, then fulfillment status.
    const headerStatuses = page
      .getByRole('heading', { level: 1 })
      .first()
      .locator('xpath=..')
      .locator('[data-slot="status-badge"]')
    await expect(headerStatuses.filter({ hasText: /^backorder$/i })).toBeVisible({
      timeout: 15_000,
    })

    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /cancel order/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^cancel order$/i })
      .click()

    await expect(page.getByText(/^order canceled$/i)).toBeVisible({ timeout: 15_000 })
    await expect(headerStatuses.filter({ hasText: /^canceled$/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/^backorder$/i)).toHaveCount(0)
  })
})

// A placed order is edited through an order change: the totals card shows the
// server's own preview of the staged edit — balance change included — and
// nothing is written until Save applies it.
test.describe('placed order editing', () => {
  test('previews the balance a quantity change leaves and applies it on save', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const orderUrl = `${ORDERS_PATH(creds.store_id)}/${order.id}`

    await page.goto(`${orderUrl}/edit`)
    await expect(page.getByRole('heading', { name: /edit order/i })).toBeVisible({
      timeout: 15_000,
    })

    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toHaveValue('1', { timeout: 15_000 })
    await quantity.fill('2')

    await expect(page.getByText(/^balance change$/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByTestId('order-balance-change')).toHaveText(/^\+/)
    await expect(page.getByText(/the customer has a balance to pay/i)).toBeVisible()

    // The preview wrote nothing: leaving without saving keeps the saved line.
    await page.goto(orderUrl)
    await page.goto(`${orderUrl}/edit`)
    await expect(page.locator('input[type="number"]').first()).toHaveValue('1', {
      timeout: 15_000,
    })

    await page.locator('input[type="number"]').first().fill('2')
    await expect(page.getByTestId('order-balance-change')).toBeVisible({ timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(orderUrl, { timeout: 15_000 })

    await page.goto(`${orderUrl}/edit`)
    await expect(page.locator('input[type="number"]').first()).toHaveValue('2', {
      timeout: 15_000,
    })
  })

  // One open change per order: a change left waiting (here, through the API)
  // is a conflict to resolve, and the merchant is told why Save did nothing.
  test('refuses to save while another change to the order is open', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const orderUrl = `${ORDERS_PATH(creds.store_id)}/${order.id}`
    const { items } = await adminRequest<{ items: { id: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}?expand=items`,
    )
    await adminRequest(page, creds, 'post', `/orders/${order.id}/order_changes`, {
      actions: [{ kind: 'update_item', line_item_id: items[0].id, quantity: 5 }],
    })

    await page.goto(`${orderUrl}/edit`)
    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toHaveValue('1', { timeout: 15_000 })
    await quantity.fill('2')
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(page.getByText(/another change to this order is in progress/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(page).toHaveURL(`${orderUrl}/edit`)
  })

  // A discount on a placed order is an order change too: it is recorded with
  // the order's changes and waits for an open one like Save does.
  test('records a discount as an order change and refuses one while another change is open', async ({
    page,
  }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const orderUrl = `${ORDERS_PATH(creds.store_id)}/${order.id}`

    async function addDiscount(label: string) {
      await page.getByRole('button', { name: /^add discount$/i }).click()
      const dialog = page.getByRole('dialog')
      await dialog.getByLabel(/label/i).fill(label)
      await dialog.locator('input[name="value"]').fill('1.00')
      await dialog.getByRole('button', { name: /^add discount$/i }).click()
    }

    await page.goto(orderUrl)
    await addDiscount('Goodwill')
    await expect(page.getByText('Goodwill', { exact: true })).toBeVisible({ timeout: 15_000 })

    const changes = await adminRequest<{ data: { status: string; actions: { kind: string }[] }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}/order_changes`,
    )
    expect(changes.data.map((change) => [change.status, change.actions[0].kind])).toEqual([
      ['confirmed', 'add_discount'],
    ])

    const { items } = await adminRequest<{ items: { id: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}?expand=items`,
    )
    await adminRequest(page, creds, 'post', `/orders/${order.id}/order_changes`, {
      actions: [{ kind: 'update_item', line_item_id: items[0].id, quantity: 5 }],
    })

    await page.reload()
    await addDiscount('Second thoughts')
    await expect(page.getByText(/another change to this order is in progress/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  // Removing a discount deletes its row, so the timeline names it from the change.
  test('names a removed discount on the timeline', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const { data } = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'post',
      `/orders/${order.id}/discounts`,
      { label: 'Goodwill', value: '1.00' },
    )
    await adminRequest(page, creds, 'delete', `/orders/${order.id}/discounts/${data[0].id}`)

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const removal = page.locator('[data-kind="order_change.confirmed"]').first()
    await removal.getByRole('button', { name: 'Show details' }).click({ timeout: 15_000 })
    await expect(removal.getByText('Removed the discount “Goodwill”')).toBeVisible()
  })

  // The order page is where a merchant asks "who changed this, and when?",
  // so every change is listed there, a waiting one included.
  test('shows the order’s timeline with comments and changes', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const orderUrl = `${ORDERS_PATH(creds.store_id)}/${order.id}`

    await page.goto(orderUrl)
    const timeline = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByText('Timeline', { exact: true }) })
    await expect(timeline.getByText(/^Order placed · /)).toBeVisible({ timeout: 15_000 })

    // A payment entry opens the payment, as its row in the payments card does.
    await timeline.getByTestId('timeline-payment-link').first().click()
    const paymentSheet = page.getByRole('dialog')
    await expect(paymentSheet).toBeVisible()
    await expect(page).not.toHaveURL(/payment=/)
    await page.keyboard.press('Escape')
    await expect(paymentSheet).toBeHidden()

    // A comment can be posted, edited soon after, and deleted by its author.
    await timeline.getByLabel('Leave a comment…').fill('Customer asked to hold the parcel')
    await timeline.getByRole('button', { name: /^post$/i }).click()
    const comment = timeline.locator('li[data-kind="comment"]')
    await expect(comment.getByText('Customer asked to hold the parcel')).toBeVisible()
    await comment.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: /^edit comment$/i }).click()
    await comment.getByLabel('Edit comment').fill('Customer asked to hold the parcel until Tuesday')
    await comment.getByRole('button', { name: /^save$/i }).click()
    await expect(comment.getByText('Customer asked to hold the parcel until Tuesday')).toBeVisible()
    await expect(comment).toContainText('edited')
    await comment.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: /^delete comment$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(timeline.locator('li[data-kind="comment"]')).toHaveCount(0)

    // Saving an edit records one entry, with what it changed.
    await page.goto(`${orderUrl}/edit`)
    const quantity = page.locator('input[type="number"]').first()
    await expect(quantity).toHaveValue('1', { timeout: 15_000 })
    await quantity.fill('2')
    await expect(page.getByTestId('order-balance-change')).toBeVisible({ timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(orderUrl, { timeout: 15_000 })

    const changed = timeline.locator('li[data-kind="order_change.confirmed"]')
    // Saved by the signed-in admin, so the entry names them.
    await expect(changed).toContainText(` · ${creds.admin_email}`, { timeout: 15_000 })
    await changed.getByRole('button', { name: /^show details$/i }).click({ timeout: 15_000 })
    await expect(changed.getByText(/to a quantity of 2$/)).toBeVisible()
    await expect(changed.getByText(/^Total .+ → .+$/)).toBeVisible()

    // A change requested through the API waits on top until it is applied.
    const { items } = await adminRequest<{ items: { id: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}?expand=items`,
    )
    await adminRequest(page, creds, 'post', `/orders/${order.id}/order_changes`, {
      actions: [{ kind: 'update_item', line_item_id: items[0].id, quantity: 5 }],
    })
    await page.reload()
    const requested = page.getByTestId('requested-order-change')
    await expect(requested.getByText('A change is waiting to be applied')).toBeVisible({
      timeout: 15_000,
    })
    await expect(requested.getByText(/to a quantity of 5$/)).toBeVisible()

    await requested.getByRole('button', { name: /^apply change$/i }).click()
    await expect(requested).toHaveCount(0, { timeout: 15_000 })
    await expect(timeline.locator('li[data-kind="order_change.confirmed"]')).toHaveCount(2)
  })

  // A requested change is dropped for good, so discarding it asks first.
  test('asks before discarding a requested change', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const { items } = await adminRequest<{ items: { id: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}?expand=items`,
    )
    await adminRequest(page, creds, 'post', `/orders/${order.id}/order_changes`, {
      actions: [{ kind: 'update_item', line_item_id: items[0].id, quantity: 5 }],
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const requested = page.getByTestId('requested-order-change')
    await expect(requested.getByText('A change is waiting to be applied')).toBeVisible({
      timeout: 15_000,
    })

    await requested.getByRole('button', { name: /^discard$/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /discard this change\?/i })).toBeVisible()
    await expect(
      dialog.getByText(`The change requested on order ${order.number} is dropped`),
    ).toBeVisible()
    await dialog.getByRole('button', { name: /^cancel$/i }).click()
    await expect(dialog).toHaveCount(0)
    await expect(requested).toBeVisible()

    await requested.getByRole('button', { name: /^discard$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^discard$/i })
      .click()
    await expect(requested).toHaveCount(0, { timeout: 15_000 })

    const changes = await adminRequest<{ data: { status: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}/order_changes`,
    )
    expect(changes.data.map((change) => change.status)).not.toContain('requested')
  })

  // An email is recorded once it has left, to the address on the order. The
  // test app runs without spree_emails, so the events its mailers publish are
  // published here, as an integration sending an email in Spree's place does.
  test('shows the emails sent to the customer, and who asked for a resend', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1 })
    const sent = JSON.parse(
      runRailsBootstrap(
        `
        order = Spree::Order.find_by_prefix_id('${order.id}')
        order.publish_event('order.confirmation_sent')
        admin = Spree.admin_user_class.find_by!(email: '${creds.admin_email}')
        Spree::Current.set(actor: admin) { order.publish_event('order.confirmation_sent', nil, { resend: true }) }
        fulfillment = order.fulfillments.first
        fulfillment.publish_event('fulfillment.fulfilled_notification_sent')
        puts({ email: order.email, fulfillment: fulfillment.number }.to_json)
        `,
        RAILS_ENV,
      ),
    ) as { email: string; fulfillment: string }

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const timeline = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByText('Timeline', { exact: true }) })
    const confirmations = timeline.locator('li[data-kind="order.confirmation_sent"]')
    await expect(confirmations).toHaveCount(2, { timeout: 15_000 })
    await expect(
      confirmations.filter({ hasText: `Order confirmation sent to ${sent.email}` }),
    ).not.toContainText(creds.admin_email)
    await expect(
      confirmations.filter({ hasText: `Order confirmation resent to ${sent.email}` }),
    ).toContainText(` · ${creds.admin_email}`)
    await expect(
      timeline.locator('li[data-kind="fulfillment.fulfilled_notification_sent"]'),
    ).toContainText(`Shipping update for fulfillment ${sent.fulfillment} sent to ${sent.email}`)
  })
})

test.describe('order addresses', () => {
  // Regression: the dashboard sent `shipping_address` while the API permitted
  // only `ship_address`, so the request succeeded and the address never
  // changed. Asserting on the rendered card is what catches that — the
  // mutation itself resolved happily throughout.
  test('saves an edited shipping address onto the order', async ({ page }) => {
    const creds = await login(page)
    await page.goto(NEW_ORDER_PATH(creds.store_id))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

    await fillNewOrderForm(page, `e2e-order-address-${Date.now()}@example.com`)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/orders/or_[^/]+$`), {
      timeout: 15_000,
    })

    await page.getByRole('button', { name: /edit shipping address/i }).click()

    // Named, because the country and state comboboxes inside the sheet are
    // themselves dialogs.
    const dialog = page.getByRole('dialog', { name: /edit shipping address/i })
    await expect(dialog).toBeVisible({ timeout: 15_000 })

    const street = `${Date.now()} Vine Street`
    await fillAddressForm(page, {
      firstName: 'Ada',
      lastName: 'Lovelace',
      address1: street,
      city: 'Brooklyn',
      postalCode: '11201',
      phone: '555-0142',
      country: 'United States',
      state: 'New York',
    })

    await dialog.getByRole('button', { name: /^save$/i }).click()

    await expect(dialog).toBeHidden({ timeout: 15_000 })
    await expect(page.getByText(street)).toBeVisible({ timeout: 15_000 })
  })

  test('uses the shipping address for billing', async ({ page }) => {
    const creds = await login(page)
    const street = `${Date.now()} Paryska Street`
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-order-same-address-${Date.now()}@example.com`,
      shipping_address: {
        first_name: 'Ada',
        last_name: 'Lovelace',
        address1: street,
        city: 'Los Angeles',
        country_code: 'US',
        state_code: 'CA',
        postal_code: '90001',
        phone: '5555555555',
      },
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const sameAsShipping = page.getByRole('button', { name: /same as shipping address/i })
    await expect(sameAsShipping).toBeVisible({ timeout: 15_000 })
    await sameAsShipping.click()

    await expect(sameAsShipping).toBeHidden({ timeout: 15_000 })
    await expect(page.getByText(/^same as shipping address$/i)).toBeVisible()
    await expect(page.getByText(street)).toHaveCount(1)
  })

  // What a market may buy is decided per market, so a draft in one market
  // cannot be placed with an address in another's country
  // (docs/plans/6.1-product-market-availability.md). The seeded "Europe"
  // market sells to Germany only (see global-setup.ts).
  test('refuses to complete a draft that ships outside its market', async ({ page }) => {
    const creds = await login(page)
    const markets = await adminRequest<{ data: { id: string; name: string }[] }>(
      page,
      creds,
      'get',
      '/markets',
    )
    const europe = markets.data.find((market) => market.name === 'Europe')
    expect(europe).toBeTruthy()
    // An item, so the draft is refused for where it ships rather than for
    // being empty.
    const locations = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      '/stock_locations',
    )
    const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      creds,
      'get',
      '/channels',
    )
    const sku = `E2E-OUTSIDE-MARKET-${Date.now()}`
    await seedRecord(page, creds, '/products', {
      name: `Outside market line ${sku}`,
      status: 'active',
      prices: [{ amount: '12.00', currency: 'EUR' }],
      publications: [{ channel_id: channels.data.find((channel) => channel.default)?.id }],
      variants: [
        {
          options: [],
          sku,
          track_inventory: true,
          stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 10 }],
        },
      ],
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${sku}`,
    )
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-order-outside-market-${Date.now()}@example.com`,
      market_id: europe?.id,
      items: [{ variant_id: variants.data[0].id, quantity: 1 }],
      shipping_address: {
        first_name: 'Ada',
        last_name: 'Lovelace',
        address1: `${Date.now()} Market Street`,
        city: 'Los Angeles',
        country_code: 'US',
        state_code: 'CA',
        postal_code: '90001',
        phone: '5555555555',
      },
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const complete = page.getByRole('button', { name: /^complete order$/i })
    await expect(complete).toBeVisible({ timeout: 15_000 })
    await complete.click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^complete order$/i })
      .click()

    await expect(page.getByText(/cannot be shipped to United States/i)).toBeVisible({
      timeout: 15_000,
    })
    await page.reload()
    await expect(page.getByRole('button', { name: /^complete order$/i })).toBeVisible({
      timeout: 15_000,
    })
  })

  // Goods that ship need somewhere to go: a draft with no shipping address
  // stays a draft until one is added.
  test('refuses to complete a draft that ships with no shipping address', async ({ page }) => {
    const creds = await login(page)
    const locations = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      '/stock_locations',
    )
    const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      creds,
      'get',
      '/channels',
    )
    const stamp = Date.now()
    const sku = `E2E-NO-ADDRESS-${stamp}`
    // A profile of its own that ships to an address, so the store's default
    // profile (which delivers nothing) stays as other specs expect it.
    const profile = await adminRequest<{ id: string }>(page, creds, 'post', '/delivery_profiles', {
      name: `Ships to an address ${stamp}`,
      kind: 'shipping',
    })
    await adminRequest(page, creds, 'post', '/delivery_methods', {
      name: `Courier ${stamp}`,
      delivery_profile_id: profile.id,
    })
    await seedRecord(page, creds, '/products', {
      name: `Unaddressed line ${stamp}`,
      status: 'active',
      delivery_profile_id: profile.id,
      prices: [{ amount: '12.00', currency: 'USD' }],
      publications: [{ channel_id: channels.data.find((channel) => channel.default)?.id }],
      variants: [
        {
          options: [],
          sku,
          track_inventory: true,
          stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 10 }],
        },
      ],
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${sku}`,
    )
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-order-no-address-${stamp}@example.com`,
      items: [{ variant_id: variants.data[0].id, quantity: 1 }],
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const complete = page.getByRole('button', { name: /^complete order$/i })
    await expect(complete).toBeVisible({ timeout: 15_000 })
    await complete.click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^complete order$/i })
      .click()

    await expect(page.getByText(/shipping address is required/i)).toBeVisible({
      timeout: 15_000,
    })
    await page.reload()
    await expect(page.getByRole('button', { name: /^complete order$/i })).toBeVisible({
      timeout: 15_000,
    })
  })

  // An empty draft would place a 0.00 order and email the customer about it.
  test('refuses to complete a draft with no items', async ({ page }) => {
    const creds = await login(page)
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-order-empty-${Date.now()}@example.com`,
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const complete = page.getByRole('button', { name: /^complete order$/i })
    await expect(complete).toBeVisible({ timeout: 15_000 })
    await complete.click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^complete order$/i })
      .click()

    await expect(page.getByText(/add at least one item to the order/i)).toBeVisible({
      timeout: 15_000,
    })
    await page.reload()
    await expect(page.getByRole('button', { name: /^complete order$/i })).toBeVisible({
      timeout: 15_000,
    })
  })

  // The New Order form never sends a quantity below 1, so this goes through
  // the API the form uses: such an item used to be dropped, leaving an empty
  // draft behind.
  test('refuses to create an order with an item at quantity zero', async ({ page }) => {
    const creds = await login(page)
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      '/variants?per_page=1',
    )
    const email = `e2e-order-zero-quantity-${Date.now()}@example.com`

    const res = await page.request.post('/api/v3/admin/orders', {
      headers: {
        Authorization: `Bearer ${creds.accessToken}`,
        'X-Spree-Store-Id': creds.store_id,
      },
      data: { email, items: [{ variant_id: variants.data[0].id, quantity: 0 }] },
    })

    expect(res.status()).toBe(422)
    expect((await res.json()).error.message).toBe('Quantity must be at least 1 (item 1)')
    const orders = await adminRequest<{ data: unknown[] }>(
      page,
      creds,
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(email)}`,
    )
    expect(orders.data).toHaveLength(0)
  })
})

test.describe('order customer', () => {
  test("changes a guest order's email", async ({ page }) => {
    const creds = await login(page)
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-guest-${Date.now()}@example.com`,
    })
    const newEmail = `e2e-guest-renamed-${Date.now()}@example.com`

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    await page.getByRole('button', { name: /edit customer/i }).click()
    const editor = page.getByRole('form', { name: /edit customer/i })
    await editor.getByLabel(/email/i).fill(newEmail)
    await editor.getByRole('button', { name: /^save$/i }).click()

    await expect(editor).toBeHidden({ timeout: 15_000 })
    await expect(page.getByText(newEmail)).toBeVisible({ timeout: 15_000 })
  })

  test('lists customers by name and adds a new one from the picker', async ({ page }) => {
    const creds = await login(page)
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      email: `e2e-guest-${Date.now()}@example.com`,
    })
    const stamp = Date.now()
    const email = `e2e-new-customer-${stamp}@example.com`

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    await page.getByRole('button', { name: /edit customer/i }).click()
    const editor = page.getByRole('form', { name: /edit customer/i })
    const picker = editor.locator('#order-customer-picker')

    // Existing customers read by name, with the email under it.
    await picker.fill('Promo')
    const promo = page.getByRole('option').filter({ hasText: 'Promo Customer' })
    await expect(promo).toBeVisible({ timeout: 15_000 })
    await expect(promo).toContainText(FIXTURE_PROMO_CUSTOMER_EMAIL)

    // One not on file is created from the picker and chosen straight away.
    await page.getByRole('button', { name: /^add new customer$/i }).click()
    const sheet = page.getByRole('dialog', { name: /new customer/i })
    await sheet.getByLabel(/^email$/i).fill(email)
    await sheet.getByLabel(/^first name$/i).fill('Ada')
    await sheet.getByLabel(/^last name$/i).fill(`Picker ${stamp}`)
    await sheet.getByRole('button', { name: /^create customer$/i }).click()
    await expect(sheet).toBeHidden({ timeout: 15_000 })
    await expect(picker).toHaveValue(`Ada Picker ${stamp}`)

    await editor.getByRole('button', { name: /^save$/i }).click()
    await expect(editor).toBeHidden({ timeout: 15_000 })
    await expect(page.getByRole('link', { name: `Ada Picker ${stamp}`, exact: true })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('detaches the customer, leaving a guest order', async ({ page }) => {
    const creds = await login(page)
    const customers = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/customers?q[email_eq]=${encodeURIComponent(FIXTURE_PROMO_CUSTOMER_EMAIL)}`,
    )
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      customer_id: customers.data[0].id,
    })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const customerLink = page.getByRole('link', { name: 'Promo Customer', exact: true })
    await expect(customerLink).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /edit customer/i }).click()
    const editor = page.getByRole('form', { name: /edit customer/i })
    await editor.locator('[data-slot="combobox-clear"]').click()
    await expect(editor.getByLabel(/email/i)).toHaveValue(FIXTURE_PROMO_CUSTOMER_EMAIL)
    await editor.getByRole('button', { name: /^save$/i }).click()

    // A draft without store credit or a gift card only warns about the move.
    const confirmDialog = page.getByRole('dialog')
    await expect(confirmDialog).toContainText('This order will become a guest order')
    await expect(confirmDialog).not.toContainText('Store credit')
    await confirmDialog.getByRole('button', { name: /^change customer$/i }).click()

    await expect(editor).toBeHidden({ timeout: 15_000 })
    await expect(customerLink).toBeHidden({ timeout: 15_000 })
    await expect(page.getByText(FIXTURE_PROMO_CUSTOMER_EMAIL)).toBeVisible()
  })

  test("takes the first customer's store credit off a draft moved to another customer", async ({
    page,
  }) => {
    const creds = await login(page)
    const firstCustomer = await adminRequest<{ id: string }>(page, creds, 'post', '/customers', {
      email: `e2e-credit-owner-${Date.now()}@example.com`,
    })
    await adminRequest(page, creds, 'post', `/customers/${firstCustomer.id}/store_credits`, {
      amount: '15.00',
      currency: 'USD',
      memo: 'E2E credit that stays with its owner',
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    )
    const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
      customer_id: firstCustomer.id,
      items: [{ variant_id: variants.data[0].id, quantity: 1 }],
    })
    await adminRequest(page, creds, 'post', `/orders/${order.id}/store_credits`, {
      amount: '15.00',
    })
    const withCredit = await adminRequest<{ total: string; amount_due: string }>(
      page,
      creds,
      'get',
      `/orders/${order.id}`,
    )
    expect(withCredit.amount_due).not.toBe(withCredit.total)

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const outstanding = page
      .getByTestId('order-totals')
      .getByText(/^outstanding balance$/i)
      .locator('..')
    await expect(outstanding).toContainText(formatMoney(withCredit.amount_due, 'USD', 'en'), {
      timeout: 15_000,
    })
    await page.getByRole('button', { name: /edit customer/i }).click({ timeout: 15_000 })
    const editor = page.getByRole('form', { name: /edit customer/i })
    await editor.locator('[data-slot="combobox-clear"]').click()
    await editor.locator('#order-customer-picker').fill('Promo')
    await page.getByRole('option').filter({ hasText: FIXTURE_PROMO_CUSTOMER_EMAIL }).first().click()
    await editor.getByRole('button', { name: /^save$/i }).click()

    const confirmDialog = page.getByRole('dialog')
    await expect(confirmDialog).toContainText('This order will move to the new customer.')
    await expect(confirmDialog).toContainText(
      'Store credit and gift cards the previous customer applied will be removed and returned to them, so the amount due goes back up.',
    )
    await confirmDialog.getByRole('button', { name: /^cancel$/i }).click()
    await expect(confirmDialog).toBeHidden()

    // Cancelling sends nothing: the order keeps its customer and its credit.
    const kept = await adminRequest<{ customer_id: string; amount_due: string }>(
      page,
      creds,
      'get',
      `/orders/${order.id}`,
    )
    expect(kept.customer_id).toBe(firstCustomer.id)
    expect(kept.amount_due).toBe(withCredit.amount_due)
    await expect(outstanding).toContainText(formatMoney(withCredit.amount_due, 'USD', 'en'))

    await editor.getByRole('button', { name: /^save$/i }).click()
    await confirmDialog.getByRole('button', { name: /^change customer$/i }).click()

    await expect(editor).toBeHidden({ timeout: 15_000 })
    await expect(page.getByRole('link', { name: 'Promo Customer', exact: true })).toBeVisible({
      timeout: 15_000,
    })

    // The credit goes back to its owner, so the whole total is owed again.
    await expect(outstanding).toContainText(formatMoney(withCredit.total, 'USD', 'en'), {
      timeout: 15_000,
    })

    const moved = await adminRequest<{ total: string; amount_due: string }>(
      page,
      creds,
      'get',
      `/orders/${order.id}`,
    )
    expect(moved.amount_due).toBe(moved.total)
  })

  test('asks before removing the customer from a placed order', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    const customerLink = page.getByRole('link', { name: 'Promo Customer', exact: true })
    await expect(customerLink).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /edit customer/i }).click()
    const editor = page.getByRole('form', { name: /edit customer/i })
    await editor.locator('[data-slot="combobox-clear"]').click()
    await editor.getByRole('button', { name: /^save$/i }).click()

    await page.getByRole('button', { name: /^remove customer$/i }).click()

    await expect(editor).toBeHidden({ timeout: 15_000 })
    await expect(customerLink).toBeHidden({ timeout: 15_000 })
  })
})

test.describe('order discounts and credit', () => {
  // The API refuses a gift card on a placed order, so the page does not offer one.
  test('offers no gift card on a placed order', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${order.id}`)
    await expect(page.getByTestId('order-totals')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /^apply$/i })).toHaveCount(0)
  })
})

test.describe('order tags', () => {
  async function createDraft(page: Page, storeId: string, email: string) {
    await page.goto(NEW_ORDER_PATH(storeId))
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })
    await fillNewOrderForm(page, email)
    await page.locator('button[type="submit"]').click()
    await expect(page).toHaveURL(new RegExp(`/${storeId}/orders/or_[^/]+$`), { timeout: 15_000 })
  }

  function tagsCard(page: Page) {
    return page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^tags$/i }) })
  }

  // The order tag vocabulary is fetched by its short name (`order`); a tag
  // saved on one order is offered as an existing tag on the next.
  test('tags an order and offers the tag on another order', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const tagName = `e2e-order-tag-${suffix}`

    await createDraft(page, creds.store_id, `e2e-order-tag-a-${suffix}@example.com`)
    await page.getByRole('button', { name: /^tags$/i }).click()
    const input = tagsCard(page).getByPlaceholder(/type to add tags/i)
    await input.fill(tagName)
    await input.press('Enter')
    await tagsCard(page)
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(tagsCard(page).getByText(tagName, { exact: true })).toBeVisible({
      timeout: 15_000,
    })
    await expect(tagsCard(page).getByPlaceholder(/type to add tags/i)).toHaveCount(0)

    await createDraft(page, creds.store_id, `e2e-order-tag-b-${suffix}@example.com`)
    await page.getByRole('button', { name: /^tags$/i }).click()
    await tagsCard(page)
      .getByPlaceholder(/type to add tags/i)
      .fill(tagName)
    await expect(page.getByRole('option', { name: tagName, exact: true })).toBeVisible({
      timeout: 15_000,
    })
  })
})

test.describe('order payments', () => {
  test("links a card payment to its page at the gateway's dashboard", async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    await page.goto(`/${creds.comma_store_id}/orders/${orders.data[0].id}`)

    await page
      .getByTestId('payment-item')
      .filter({ hasText: FIXTURE_BOGUS_GATEWAY })
      .getByRole('button', { name: /^actions$/i })
      .click({ timeout: 15_000 })

    const link = page.getByRole('menuitem', { name: `View at ${FIXTURE_BOGUS_GATEWAY}` })
    await expect(link).toHaveAttribute(
      'href',
      `https://dashboard.bogus.example/payments/${FIXTURE_BOGUS_TRANSACTION_ID}`,
    )
    await expect(link).toHaveAttribute('target', '_blank')
  })

  test("shows a card payment's checks and captures", async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    await page.goto(`/${creds.comma_store_id}/orders/${orders.data[0].id}`)

    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(row.getByText('Failed card checks')).toBeVisible({ timeout: 15_000 })

    await row.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: 'View details' }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText(FIXTURE_BOGUS_TRANSACTION_ID)).toBeVisible()
    await expect(dialog.getByText('Did not pass')).toHaveCount(2)
    await expect(dialog.getByText('CVV does not match')).toBeVisible()
    // Each check says what its code means and what to do, not just the code.
    await expect(dialog.getByText("Street address didn't match")).toBeVisible()
    await expect(dialog.getByText("Postal code didn't match")).toBeVisible()
    await expect(
      dialog.getByText("The code entered doesn't match the card issuer's records."),
    ).toBeVisible()
    await expect(
      dialog.getByText(/^Confirm the order with the customer before you ship, especially/),
    ).toBeVisible()
    await expect(dialog.getByText(/^Whoever paid may not have the card in hand\./)).toBeVisible()
    await expect(dialog.getByTestId('payment-capture-row')).toContainText(FIXTURE_BOGUS_CAPTURE_ID)
    await expect(dialog.getByRole('row').filter({ hasText: '€10.00' })).toBeVisible()
  })

  test('does not warn about a card whose postal code matched and street was not checked', async ({
    page,
  }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_POSTAL_ONLY_ORDER_EMAIL)}`,
    )
    await page.goto(`/${creds.comma_store_id}/orders/${orders.data[0].id}`)

    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText('Failed card checks')).toHaveCount(0)
    await expect(row.getByText('Card checks not available')).toHaveCount(0)

    await row.getByRole('button', { name: /^open payment/i }).click()
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText('Passed')).toHaveCount(2)
    await expect(sheet.getByText('Did not pass')).toHaveCount(0)
  })

  test('shows what a payment was made with and why the gateway refused it', async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    const orderId = orders.data[0].id

    // Refusing a card for real needs a checkout, so the order payload reports
    // the fixture's payment as refused twice.
    await page.route(`**/api/v3/admin/orders/${orderId}**`, async (route) => {
      const url = new URL(route.request().url())
      if (route.request().method() !== 'GET' || !url.pathname.endsWith(`/orders/${orderId}`)) {
        return route.fallback()
      }
      const response = await route.fetch()
      const order = await response.json()
      order.payments = order.payments.slice(0, 1).map((payment: object) => ({
        ...payment,
        status: 'failed',
        metadata: {
          gateway_processing_errors: [
            { message: 'Card declined' },
            { message: 'Insufficient funds' },
          ],
          erp_reference: 'ERP-E2E-1',
        },
      }))
      await route.fulfill({ response, json: order })
    })

    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    // The list names the card and gives the latest refusal.
    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(row.getByText(/^Visa •••• \d{4}$/)).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText('Insufficient funds')).toBeVisible()
    await expect(row.getByText('Card declined')).toHaveCount(0)

    // The payment opens with every refusal and the rest of its metadata.
    await row.getByRole('button', { name: /^open payment/i }).click()
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText(`Refused by ${FIXTURE_BOGUS_GATEWAY}`)).toBeVisible()
    await expect(sheet.getByText('Card declined')).toBeVisible()
    await expect(sheet.getByText('Insufficient funds')).toBeVisible()
    await expect(sheet.getByText(FIXTURE_BOGUS_TRANSACTION_ID)).toBeVisible()

    await sheet.getByRole('button', { name: /metadata/i }).click()
    await expect(sheet.getByText('ERP-E2E-1')).toBeVisible()
    await expect(sheet.getByText('gateway_processing_errors')).toHaveCount(0)
  })

  test('offers capturing an authorized payment from the order header', async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    const orderId = orders.data[0].id

    // Capturing for real would change the fixture other specs read, so the
    // order payload reports one payment still waiting to be captured.
    await page.route(`**/api/v3/admin/orders/${orderId}**`, async (route) => {
      const url = new URL(route.request().url())
      if (route.request().method() !== 'GET' || !url.pathname.endsWith(`/orders/${orderId}`)) {
        return route.fallback()
      }
      const response = await route.fetch()
      const order = await response.json()
      order.payments = order.payments
        .slice(0, 1)
        .map((payment: object) => ({ ...payment, status: 'pending', can_capture: true }))
      await route.fulfill({ response, json: order })
    })

    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    // The payment row names the hold the way the order's status does.
    const row = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(row.getByText('Authorized')).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /^capture .*10\.00/i }).click()
    const dialog = page.getByRole('alertdialog').or(page.getByRole('dialog'))
    await expect(dialog.getByText('Capture this payment?')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(dialog).toBeHidden()
  })

  test('offers Void on a payment the gateway can void', async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    await page.goto(`/${creds.comma_store_id}/orders/${orders.data[0].id}`)

    await page
      .getByTestId('payment-item')
      .filter({ hasText: FIXTURE_BOGUS_GATEWAY })
      .getByRole('button', { name: /^actions$/i })
      .click({ timeout: 15_000 })

    await expect(page.getByRole('menuitem', { name: 'Void' })).toBeVisible()
  })

  test('hides Void when the gateway cannot void the payment', async ({ page }) => {
    const creds = await login(page)
    const orders = await adminRequest<{ data: { id: string }[] }>(
      page,
      { ...creds, store_id: creds.comma_store_id },
      'get',
      `/orders?q[email_eq]=${encodeURIComponent(FIXTURE_BOGUS_ORDER_EMAIL)}`,
    )
    const orderId = orders.data[0].id

    // The fixture gateway can void, so the order payload reports a gateway
    // that cannot (as Stripe does for a captured payment).
    await page.route(`**/api/v3/admin/orders/${orderId}**`, async (route) => {
      const url = new URL(route.request().url())
      if (route.request().method() !== 'GET' || !url.pathname.endsWith(`/orders/${orderId}`)) {
        return route.fallback()
      }
      const response = await route.fetch()
      const order = await response.json()
      order.payments = order.payments.map((payment: object) => ({ ...payment, can_void: false }))
      await route.fulfill({ response, json: order })
    })

    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)

    await page
      .getByTestId('payment-item')
      .filter({ hasText: FIXTURE_BOGUS_GATEWAY })
      .getByRole('button', { name: /^actions$/i })
      .click({ timeout: 15_000 })

    await expect(page.getByRole('menuitem', { name: 'View details' })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: 'Void' })).toHaveCount(0)
  })
})

test.describe('recording several payments on a draft order', () => {
  test.afterEach(async ({ page }) => deleteSeededRecords(page))

  test('suggests what is left to pay and keeps the earlier payment', async ({ page }) => {
    const creds = await login(page)
    const methodName = `E2E Bank transfer ${Date.now()}`
    await seedRecord(page, creds, '/payment_methods', {
      type: 'check',
      name: methodName,
      active: true,
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    )
    const order = await adminRequest<{ id: string; total: string; currency: string }>(
      page,
      creds,
      'post',
      '/orders',
      {
        email: `e2e-two-payments-${Date.now()}@example.com`,
        items: [{ variant_id: variants.data[0].id, quantity: 1 }],
      },
    )

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    const payments = section(page, /^payments/i)

    const addPayment = async (amount?: string) => {
      await payments.getByRole('button', { name: /^add$/i }).click({ timeout: 15_000 })
      const dialog = page.getByRole('dialog')
      await dialog.locator('#pay-method').click()
      await page.getByRole('option', { name: methodName }).click()
      if (amount) await dialog.locator('#pay-amount').fill(amount)
      return dialog
    }

    let dialog = await addPayment('5')
    await dialog.getByRole('button', { name: /^add$/i }).click()
    await expect(dialog).toBeHidden()
    await expect(payments.getByTestId('payment-item').filter({ hasText: methodName })).toHaveCount(
      1,
    )

    // The second payment is offered what the first leaves unpaid, and
    // recording it leaves the first one live.
    dialog = await addPayment()
    await expect(dialog.locator('#pay-amount')).toHaveValue(
      subtractMoney(order.total, '5', order.currency),
    )
    await dialog.getByRole('button', { name: /^add$/i }).click()
    await expect(dialog).toBeHidden()

    await expect(payments.getByTestId('payment-item').filter({ hasText: methodName })).toHaveCount(
      2,
    )
    await expect(payments.getByText(/^invalid$/i)).toHaveCount(0)
  })

  test('refuses to complete a draft its payments leave short, charging nothing', async ({
    page,
  }) => {
    const creds = await login(page)
    const methodName = `E2E Bank transfer ${Date.now()}`
    const method = await seedRecord(page, creds, '/payment_methods', {
      type: 'check',
      name: methodName,
      active: true,
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    )
    const address = {
      first_name: 'Ada',
      last_name: 'Lovelace',
      address1: `${Date.now()} Main Street`,
      city: 'Los Angeles',
      country_code: 'US',
      state_code: 'CA',
      postal_code: '90001',
      phone: '5555555555',
    }
    const order = await adminRequest<{ id: string; total: string; currency: string }>(
      page,
      creds,
      'post',
      '/orders',
      {
        email: `e2e-short-payment-${Date.now()}@example.com`,
        items: [{ variant_id: variants.data[0].id, quantity: 1 }],
        shipping_address: address,
        billing_address: address,
      },
    )
    const payment = await adminRequest<{ id: string }>(
      page,
      creds,
      'post',
      `/orders/${order.id}/payments`,
      {
        payment_method_id: method.id,
        amount: subtractMoney(order.total, '5', order.currency),
      },
    )

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    const complete = page.getByRole('button', { name: /^complete order$/i })
    await expect(complete).toBeVisible({ timeout: 15_000 })
    await complete.click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^complete order$/i })
      .click()

    await expect(page.getByText(/payments fall .*5\.00 short/i)).toBeVisible({ timeout: 15_000 })
    const after = await adminRequest<{ status: string; payment_total: string }>(
      page,
      creds,
      'get',
      `/orders/${order.id}`,
    )
    expect(after.status).toBe('draft')
    expect(after.payment_total).toMatch(/^0(\.0+)?$/)
    const payments = await adminRequest<{ data: { id: string; status: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}/payments`,
    )
    expect(payments.data.find((row) => row.id === payment.id)?.status).toBe('checkout')
  })

  test('captures what is still owed after the order total dropped below the payment', async ({
    page,
  }) => {
    const creds = await login(page)
    const methodName = `E2E Bank transfer ${Date.now()}`
    const method = await seedRecord(page, creds, '/payment_methods', {
      type: 'check',
      name: methodName,
      active: true,
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    )
    const order = await adminRequest<{ id: string; total: string; currency: string }>(
      page,
      creds,
      'post',
      '/orders',
      {
        email: `e2e-shrunk-order-${Date.now()}@example.com`,
        items: [{ variant_id: variants.data[0].id, quantity: 2 }],
      },
    )
    // Paid for both units, then one is taken off the order.
    await adminRequest(page, creds, 'post', `/orders/${order.id}/payments`, {
      payment_method_id: method.id,
    })
    const items = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}/items`,
    )
    await adminRequest(page, creds, 'patch', `/orders/${order.id}/items/${items.data[0].id}`, {
      quantity: 1,
    })
    const shrunk = await adminRequest<{ total: string }>(page, creds, 'get', `/orders/${order.id}`)

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    const payments = section(page, /^payments/i)
    const rows = payments.getByTestId('payment-item').filter({ hasText: methodName })
    await rows
      .first()
      .getByRole('button', { name: /^actions$/i })
      .click({ timeout: 15_000 })
    await page.getByRole('menuitem', { name: /^capture$/i }).click()
    await page
      .getByRole('alertdialog')
      .or(page.getByRole('dialog'))
      .getByRole('button', { name: /^capture$/i })
      .click()

    // The capture takes the new total and releases the rest of the payment.
    await expect(rows).toHaveCount(2, { timeout: 15_000 })
    const captured = rows.filter({ hasText: /completed/i })
    await expect(captured).toHaveCount(1)
    await expect(captured).toContainText(shrunk.total.replace(/\.?0+$/, ''))
    await expect(rows.filter({ hasText: /^.*void/i })).toHaveCount(1)
  })

  test('refunds part of a captured payment from its sheet, and no more than is left', async ({
    page,
  }) => {
    const creds = await login(page)
    const methodName = `E2E Bank transfer ${Date.now()}`
    const method = await seedRecord(page, creds, '/payment_methods', {
      type: 'check',
      name: methodName,
      active: true,
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    )
    const order = await adminRequest<{ id: string; total: string; currency: string }>(
      page,
      creds,
      'post',
      '/orders',
      {
        email: `e2e-refund-${Date.now()}@example.com`,
        items: [{ variant_id: variants.data[0].id, quantity: 1 }],
      },
    )
    const payment = await adminRequest<{ id: string }>(
      page,
      creds,
      'post',
      `/orders/${order.id}/payments`,
      { payment_method_id: method.id },
    )
    await adminRequest(page, creds, 'patch', `/orders/${order.id}/payments/${payment.id}/capture`)

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    await page
      .getByTestId('payment-item')
      .filter({ hasText: methodName })
      .getByRole('button', { name: /^open payment/i })
      .click({ timeout: 15_000 })
    const sheet = page.getByRole('dialog', { name: /^payment /i })
    await expect(sheet.getByText('Nothing has been refunded yet.')).toBeVisible()

    await sheet.getByRole('button', { name: /^refund$/i }).click()
    let form = page.getByRole('dialog', { name: /^refund payment/i })
    // It starts at the whole payment.
    await expect(form.getByLabel('Amount')).toHaveValue(order.total)
    await form.getByLabel('Amount').fill('1')
    // A reason the store does not have yet is typed in and added.
    const reason = `E2E goodwill ${Date.now()}`
    await form.getByLabel('Reason').click()
    await page.getByPlaceholder('Search or type a new reason').fill(reason)
    await page.getByRole('option', { name: `Add "${reason}"` }).click()
    await expect(form.getByLabel('Reason')).toHaveText(reason, { timeout: 15_000 })
    await form.getByRole('button', { name: /^refund .*1\.00/i }).click()
    await expect(form).toBeHidden({ timeout: 15_000 })
    await expect(sheet.getByTestId('payment-refund-row')).toHaveCount(1, { timeout: 15_000 })
    await expect(sheet.getByTestId('payment-refund-row')).toContainText('1.00')

    // What is left is offered next, and asking for more is refused.
    const left = subtractMoney(order.total, '1', order.currency)
    await sheet.getByRole('button', { name: /^refund$/i }).click()
    form = page.getByRole('dialog', { name: /^refund payment/i })
    await expect(form.getByLabel('Amount')).toHaveValue(left)
    await form.getByLabel('Amount').fill(order.total)
    await form.getByRole('button', { name: /^refund /i }).click()
    await expect(form.getByText(/^no more than .* can be refunded\.$/i)).toBeVisible()
    await form.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet.getByTestId('payment-refund-row')).toHaveCount(1)
  })
})

test.describe('order line custom fields', () => {
  test('shows what the buyer wrote on a line, and staff correct it', async ({ page }) => {
    const creds = await login(page)
    const label = `E2E Engraving ${Date.now()}`
    const definition = await adminRequest<{ id: string }>(
      page,
      creds,
      'post',
      '/custom_field_definitions',
      {
        namespace: 'e2e',
        key: `engraving_${Date.now()}`,
        label,
        field_type: 'short_text',
        resource_type: 'line_item',
        storefront_visible: true,
        storefront_writable: true,
      },
    )

    try {
      const order = await createPlacedOrder(page, creds.accessToken, { ship: false })
      const items = await adminRequest<{ data: Array<{ id: string }> }>(
        page,
        creds,
        'get',
        `/orders/${order.id}/items`,
      )
      await adminRequest(page, creds, 'patch', `/orders/${order.id}/items/${items.data[0].id}`, {
        custom_fields: [{ custom_field_definition_id: definition.id, value: 'Anna' }],
      })

      await page.goto(`/${creds.store_id}/orders/${order.id}`)
      await expect(page.getByText(`${label}:`)).toBeVisible({ timeout: 15_000 })
      await expect(page.getByText('Anna', { exact: true })).toBeVisible()

      await page.getByRole('button', { name: /edit details for/i }).click()
      const sheet = page.getByRole('dialog')
      await sheet.getByLabel(label).fill('Ben')
      await sheet.getByRole('button', { name: /^save$/i }).click()
      await expect(sheet).toBeHidden({ timeout: 15_000 })
      await expect(page.getByText('Ben', { exact: true })).toBeVisible({ timeout: 15_000 })

      await page.reload()
      await expect(page.getByText('Ben', { exact: true })).toBeVisible({ timeout: 15_000 })
    } finally {
      await adminRequest(page, creds, 'delete', `/custom_field_definitions/${definition.id}`)
    }
  })
})

test.describe('order dates', () => {
  // The store keeps UTC. Whichever of these zones is on another calendar day
  // right now makes the browser's own date wrong, at any hour the test runs.
  test.use({
    timezoneId: new Date().getUTCHours() >= 11 ? 'Pacific/Kiritimati' : 'Etc/GMT+12',
  })

  test("shows dates in the store's time zone, not the browser's", async ({ page }) => {
    const creds = await login(page)
    const { id } = await createPlacedOrder(page, creds.accessToken, { ship: false })
    const [order, store] = await Promise.all([
      adminRequest<{ completed_at: string }>(page, creds, 'get', `/orders/${id}`),
      adminRequest<{ timezone: string }>(page, creds, 'get', '/store'),
    ])

    await page.goto(`${ORDERS_PATH(creds.store_id)}/${id}`)
    const details = page
      .locator('[data-slot="card"]')
      .filter({ has: page.getByText(/^order details$/i) })
    await expect(
      details.getByText(formatInTimeZone(order.completed_at, store.timezone, 'PPP p')).first(),
    ).toBeVisible({ timeout: 15_000 })

    await page
      .locator('time')
      .filter({ hasText: /^placed/i })
      .hover()
    await expect(
      page.getByText(formatInTimeZone(order.completed_at, store.timezone, 'PPpp')).first(),
    ).toBeVisible()

    const popup = page.waitForEvent('popup')
    await section(page, /^fulfillments/i)
      .getByRole('button', { name: /actions/i })
      .first()
      .click()
    await page.getByRole('menuitem', { name: /packing slip/i }).click()
    await expect(
      (await popup).getByText(formatInTimeZone(order.completed_at, store.timezone, 'PPP')),
    ).toBeVisible()
  })
})
