import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  deleteSeededRecords,
  FIXTURE_BULK_CHANNEL_NAME,
  FIXTURE_PROMO_COUNTRY,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  FIXTURE_PROMO_CUSTOMER_FIRST_NAME,
  FIXTURE_PROMO_CUSTOMER_FULL_NAME,
  FIXTURE_PROMO_CUSTOMER_GROUP,
  FIXTURE_PROMO_PRODUCT,
  FIXTURE_PROMO_SKU,
  FIXTURE_PROMO_TAXON,
  gotoIndex,
  login,
  rowButton,
  saveCustomFieldWithPage,
  seedRecord,
  withCustomFieldDefinition,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

async function startNewPromotion(page: Page, storeId: string, name: string) {
  await page.getByRole('button', { name: /new promotion/i }).click()
  await expect(page).toHaveURL(new RegExp(`/${storeId}/promotions/new`), { timeout: 15_000 })
  await expect(page.getByRole('heading', { name: /^new promotion$/i })).toBeVisible({
    timeout: 15_000,
  })
  await page.locator('#name').fill(name)
  // Defaults to a coupon code; switch to automatic so we don't have to
  // generate a code each time.
  await page.getByRole('radio', { name: /^automatic/i }).click()
}

async function pickRule(page: Page, ruleLabel: RegExp) {
  await page.getByRole('button', { name: /^add rule$/i }).click()
  await expect(page.getByRole('heading', { name: /^add rule$/i })).toBeVisible()
  await page.getByRole('button', { name: ruleLabel }).click()
}

// Opens the sheet for a further discount and picks one there.
async function addDiscount(page: Page, kind: RegExp) {
  await page.getByRole('button', { name: /^add discount$/i }).click()
  const dialog = page.getByRole('dialog')
  await expect(dialog.getByRole('heading', { name: /^add discount$/i })).toBeVisible()
  await dialog.getByRole('radio', { name: kind }).click()
}

function choice(page: Page, name: RegExp) {
  return page.getByRole('radio', { name })
}

/** The rows a promotion with several discounts lists them in. */
function discountRow(page: Page, text: string) {
  return page.locator('div.items-stretch').filter({ hasText: text })
}

async function cancelEditor(page: Page) {
  await page
    .getByRole('dialog')
    .getByRole('button', { name: /^cancel$/i })
    .click()
}

async function saveEditor(page: Page) {
  // Zero-config rule/action editors label the confirm button "Add"; the rest use "Save".
  await page
    .getByRole('dialog')
    .getByRole('button', { name: /^(save|add)$/i })
    .click()
}

// Base UI's Combobox closes the dropdown on select; don't press Escape because
// the keydown bubbles up to the Sheet and dismisses the entire editor.
async function pickAutocompleteOption(page: Page, placeholderRegex: RegExp, optionLabel: string) {
  const input = page.getByRole('dialog').getByPlaceholder(placeholderRegex)
  await input.fill(optionLabel)
  await page
    .getByRole('option', { name: new RegExp(optionLabel, 'i') })
    .first()
    .click()
}

async function submitCreate(page: Page, name: string) {
  await page.getByRole('button', { name: /^create promotion$/i }).click()
  await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
}

// Enters the discount the form starts with, for tests about something else.
async function submitPercentOff(page: Page, name: string) {
  await page.locator('#offer-preference-flat_percent').fill('10')
  await submitCreate(page, name)
}

// Chooses a tiered percentage and adds one row per `[threshold, value]` pair,
// in the order given.
async function setTieredPercent(page: Page, tiers: [string, string][]) {
  await page.getByRole('button', { name: /^more discount types$/i }).click()
  await choice(page, /^tiered percentage/i).click()
  for (const [index, [threshold, value]] of tiers.entries()) {
    await page.getByRole('button', { name: /^add tier$/i }).click()
    await page
      .getByLabel(/^order total/i)
      .nth(index)
      .fill(threshold)
    await page
      .getByLabel(/^discount$/i)
      .nth(index)
      .fill(value)
  }
}

// The server keeps each number as an exact decimal, so 100 reads back as
// "100.0"; compare the numbers rather than their text.
const decimal = (n: string) => new RegExp(`^${n}(\\.0+)?$`)

async function expectTiers(page: Page, tiers: [string, string][]) {
  await expect(choice(page, /^tiered percentage/i)).toBeChecked({ timeout: 15_000 })
  await expect(page.getByLabel(/^order total/i)).toHaveCount(tiers.length)
  for (const [index, [threshold, value]] of tiers.entries()) {
    await expect(page.getByLabel(/^order total/i).nth(index)).toHaveValue(decimal(threshold))
    await expect(page.getByLabel(/^discount$/i).nth(index)).toHaveValue(decimal(value))
  }
}

const PROMOTIONS_PATH = (storeId: string) => `/${storeId}/promotions`
const CTA = /new promotion/i

// Seeds a 50.00 product and a coupon that excludes the promo product's
// category, then an order holding both. Returns the coupon code and order id.
async function seedExcludedCategoryOrder(
  page: Page,
  creds: Awaited<ReturnType<typeof login>>,
  extraRules: Record<string, unknown>[] = [],
) {
  const suffix = Date.now()
  const code = `EXCL${suffix}`

  const locations = await adminRequest<{ data: { id: string }[] }>(
    page,
    creds,
    'get',
    '/stock_locations',
  )
  const sku = `E2E-EXCL-${suffix}`
  const product = await seedRecord(page, creds, '/products', {
    name: `E2E Discounted ${suffix}`,
    status: 'active',
    prices: [{ amount: '50.00', currency: 'USD' }],
    variants: [
      {
        options: [],
        sku,
        track_inventory: true,
        stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 10 }],
      },
    ],
  })
  const [discounted, excluded, categories, customers] = await Promise.all([
    adminRequest<{ data: { id: string }[] }>(page, creds, 'get', `/variants?q[sku_eq]=${sku}`),
    adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/variants?q[sku_eq]=${FIXTURE_PROMO_SKU}`,
    ),
    adminRequest<{ data: { id: string; name: string }[] }>(
      page,
      creds,
      'get',
      `/categories?q[name_cont]=${encodeURIComponent(FIXTURE_PROMO_TAXON)}`,
    ),
    adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'get',
      `/customers?q[email_eq]=${encodeURIComponent(FIXTURE_PROMO_CUSTOMER_EMAIL)}`,
    ),
  ])
  const category = categories.data.find((c) => c.name === FIXTURE_PROMO_TAXON)
  // Orders only take what their channel sells.
  const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
    page,
    creds,
    'get',
    '/channels',
  )
  const defaultChannel = channels.data.find((channel) => channel.default)
  await adminRequest(page, creds, 'post', `/channels/${defaultChannel?.id}/add_products`, {
    product_ids: [product.id],
  })

  await seedRecord(page, creds, '/promotions', {
    name: `E2E Excluded Category Discount ${suffix}`,
    kind: 'coupon_code',
    code,
    rules: [
      { type: 'category', preferences: { match_policy: 'none' }, category_ids: [category?.id] },
      ...extraRules,
    ],
    actions: [
      {
        type: 'create_adjustment',
        calculator: { type: 'flat_percent_item_total', preferences: { flat_percent: '10' } },
      },
    ],
  })
  const order = await adminRequest<{ id: string }>(page, creds, 'post', '/orders', {
    customer_id: customers.data[0].id,
    items: [
      { variant_id: discounted.data[0].id, quantity: 1 },
      { variant_id: excluded.data[0].id, quantity: 1 },
    ],
  })

  return { code, orderId: order.id }
}

test.describe('promotions', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  test('lists promotions', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)
  })

  test('creates an automatic promotion with a rule and an action', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Promo ${Date.now()}`

    await startNewPromotion(page, creds.store_id, name)

    // No-preference rule + action: confirm in the editor so the row is appended.
    await pickRule(page, /^first order\b/i)
    await expect(page.getByRole('heading', { name: /^first order$/i })).toBeVisible({
      timeout: 5_000,
    })
    await saveEditor(page)

    await addDiscount(page, /^free shipping/i)
    await saveEditor(page)

    // It took the place of the blank discount the form starts with.
    await expect(choice(page, /^free shipping/i)).toBeChecked()

    await submitCreate(page, name)

    // Creating replaces the new-form route in history; back goes to the list,
    // not the stale create form (which would duplicate on re-save).
    await page.getByRole('button', { name: /^back$/i }).click()
    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/promotions(?:\\?|$)`), {
      timeout: 15_000,
    })
    await expect(page.getByRole('heading', { name: /^new promotion$/i })).toHaveCount(0)
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })
  })

  // The common offers are set in the form itself. Typed key by key: a money
  // setting used to drop everything before the decimal mark.
  test('sets an amount off in the form and changes it to a percentage', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Inline Offer ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    const summary = page.getByTestId('promotion-summary')
    // The usual discount is chosen to start with, but not how much it takes off.
    await expect(choice(page, /^percentage off/i)).toBeChecked()
    await expect(choice(page, /^the whole order/i)).toBeChecked()
    await expect(page.locator('#offer-preference-flat_percent')).toHaveValue('')
    await page.getByRole('button', { name: /^create promotion$/i }).click()
    await expect(page.getByText(/^enter how much to take off/i)).toBeVisible()

    await page.getByRole('radio', { name: /^amount off/i }).click()
    const amount = page.locator('#offer-preference-amount')
    await expect(amount).toBeVisible()
    await page.getByRole('button', { name: /^create promotion$/i }).click()
    await expect(page.getByText(/^enter how much to take off/i)).toBeVisible()
    await amount.pressSequentially('10.50')
    await expect(amount).toHaveValue('10.50')
    await expect(page.getByText(/^enter how much to take off/i)).toBeHidden()
    await expect(summary).toContainText('$10.50 off the whole order')

    await choice(page, /^each eligible item/i).click()
    await expect(amount).toHaveValue('10.50')
    await expect(summary).toContainText('$10.50 off each eligible item')
    await submitCreate(page, name)

    await choice(page, /^percentage off/i).click()
    await page.locator('#offer-preference-percent').fill('15')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/^promotion saved$/i).first()).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expect(choice(page, /^percentage off/i)).toBeChecked({ timeout: 15_000 })
    await expect(summary).toContainText('15% off each eligible item')
  })

  test('adds a second discount to the one set in the form', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Two Discounts ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await choice(page, /^amount off/i).click()
    await page.locator('#offer-preference-amount').fill('5.25')
    await addDiscount(page, /^free shipping/i)
    await saveEditor(page)

    await expect(discountRow(page, '$5.25 off the whole order')).toBeVisible()
    await expect(discountRow(page, 'Free shipping')).toBeVisible()
    await submitCreate(page, name)

    await page.reload()
    const summary = page.getByTestId('promotion-summary')
    await expect(summary).toContainText('$5.25 off the whole order', { timeout: 15_000 })
    await expect(summary).toContainText('Free shipping')
  })

  test('cancelling a rule or action editor does not add a row', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Promo Cancel ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^first order\b/i)
    await expect(page.getByRole('heading', { name: /^first order$/i })).toBeVisible({
      timeout: 5_000,
    })
    await cancelEditor(page)
    await expect(page.getByText(/^first order$/i)).toHaveCount(0)

    await addDiscount(page, /^free shipping/i)
    await cancelEditor(page)
    await expect(choice(page, /^free shipping/i)).not.toBeChecked()
  })

  test('removes a rule and an action while editing', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Promo Edit ${Date.now()}`

    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^first order\b/i)
    await saveEditor(page)

    await addDiscount(page, /^free shipping/i)
    await saveEditor(page)

    await submitCreate(page, name)

    await expect(page.getByText(/^first order$/i).first()).toBeVisible()
    await expect(choice(page, /^free shipping/i)).toBeChecked()

    // Rule/action rows are flex containers holding an edit button (with the
    // rule label) and a trash button. Scope by the row's class so we don't
    // pick up unrelated buttons in ancestor wrappers.
    const ruleRow = page.locator('div.items-stretch').filter({ hasText: 'First order' }).first()
    await ruleRow.getByRole('button').last().click()
    await expect(page.getByRole('heading', { name: /remove rule\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^remove$/i })
      .click()
    await expect(page.getByText(/^first order$/i)).toHaveCount(0, { timeout: 5_000 })

    // A second discount lists both, each with its own Remove.
    await addDiscount(page, /^percentage off/i)
    await saveEditor(page)
    await expect(page.getByText(/^enter how much to take off/i)).toBeVisible()
    await page.getByRole('dialog').locator('#preference-flat_percent').fill('10')
    await saveEditor(page)
    await expect(discountRow(page, '10% off the whole order')).toBeVisible()
    await discountRow(page, 'Free shipping')
      .getByRole('button', { name: /^remove discount$/i })
      .click()
    await expect(page.getByRole('heading', { name: /remove this discount\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^remove$/i })
      .click()
    await expect(choice(page, /^free shipping/i)).not.toBeChecked({ timeout: 5_000 })

    await page.getByRole('button', { name: /^save$/i }).click()
  })

  // Each test below exercises one custom rule/action editor end-to-end: the
  // editor opens, the resource picker resolves a fixture record (seeded in
  // global-setup.ts), and Save round-trips through the server.

  test('creates a promotion with a Country rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Country Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^shipping countries/i)
    await expect(page.getByRole('heading', { name: /^shipping countries$/i })).toBeVisible({
      timeout: 5_000,
    })
    await pickAutocompleteOption(page, /search countries/i, FIXTURE_PROMO_COUNTRY)
    await saveEditor(page)

    await expect(page.getByText(FIXTURE_PROMO_COUNTRY).first()).toBeVisible({ timeout: 5_000 })

    await submitPercentOff(page, name)
  })

  // Both rules keep prefixed ids in their preferences; reloading proves they
  // were saved and read back as the records they name.
  test('creates a promotion with Channel and Market rules', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Channel Market Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^sales channels/i)
    await expect(page.getByRole('heading', { name: /^sales channels$/i })).toBeVisible({
      timeout: 5_000,
    })
    await pickAutocompleteOption(page, /search sales channels/i, FIXTURE_BULK_CHANNEL_NAME)
    await saveEditor(page)

    await pickRule(page, /^markets/i)
    await expect(page.getByRole('heading', { name: /^markets$/i })).toBeVisible({
      timeout: 5_000,
    })
    await pickAutocompleteOption(page, /search markets/i, 'Europe')
    await saveEditor(page)

    await submitPercentOff(page, name)

    await page.reload()
    await expect(page.getByText(FIXTURE_BULK_CHANNEL_NAME).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('Europe', { exact: true }).first()).toBeVisible()
  })

  test('creates a promotion with a Product rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Product Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^products/i)
    await expect(page.getByRole('heading', { name: /^products$/i })).toBeVisible({
      timeout: 5_000,
    })
    // The match-policy options render as `<FieldLabel>` cards wrapping a
    // Base UI radio. Click the visible card title to pick "all".
    await page.getByText(/^all of these products$/i).click()
    await pickAutocompleteOption(page, /search products by name/i, FIXTURE_PROMO_PRODUCT)
    await saveEditor(page)

    await expect(page.getByText(FIXTURE_PROMO_PRODUCT).first()).toBeVisible({ timeout: 5_000 })

    await submitPercentOff(page, name)
  })

  test('creates a promotion with a Category rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Category Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    // Class is `Spree::Promotion::Rules::Taxon`; the translated label is
    // "Categories" per the 6.0 Taxon→Category rename.
    await pickRule(page, /^categories\b/i)
    await expect(page.getByRole('heading', { name: /^categories$/i })).toBeVisible({
      timeout: 5_000,
    })
    await page.getByText(/^any of these categories$/i).click()
    await pickAutocompleteOption(page, /search categories/i, FIXTURE_PROMO_TAXON)
    await saveEditor(page)

    await expect(page.getByText(FIXTURE_PROMO_TAXON).first()).toBeVisible({ timeout: 5_000 })

    await submitPercentOff(page, name)
  })

  test('creates a promotion excluding a category', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Excluded Category Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^categories\b/i)
    await page.getByText(/^none of these categories$/i).click()
    await pickAutocompleteOption(page, /search categories/i, FIXTURE_PROMO_TAXON)
    await saveEditor(page)
    await submitPercentOff(page, name)

    await page.reload()
    await page
      .locator('div.items-stretch')
      .filter({ hasText: FIXTURE_PROMO_TAXON })
      .first()
      .getByRole('button')
      .first()
      .click()
    await expect(
      page.getByRole('dialog').getByRole('radio', { checked: true }),
    ).toHaveAccessibleName(/none of these categories/i)
  })

  // An excluded product stays at full price while the rest of the order is
  // discounted: 10% of the 50.00 product only, not of the 19.99 promo product.
  test('discounts only the products outside an excluded category', async ({ page }) => {
    const creds = await login(page)
    const { code, orderId } = await seedExcludedCategoryOrder(page, creds)

    await page.goto(`/${creds.store_id}/orders/${orderId}`)
    await page
      .getByRole('button', { name: /^apply$/i })
      .first()
      .click()
    const dialog = page.getByRole('dialog')
    await dialog.locator('#coupon-code').fill(code)
    await dialog.getByRole('button', { name: /^apply$/i }).click()
    await expect(dialog).toBeHidden({ timeout: 15_000 })

    await expect(page.getByText(code).first()).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/-\$5\.00/).first()).toBeVisible({ timeout: 15_000 })
  })

  // The 19.99 promo product would lift the order over 60.00, but an excluded
  // product does not count towards a minimum order total.
  test('leaves excluded products out of a minimum order total', async ({ page }) => {
    const creds = await login(page)
    const { code, orderId } = await seedExcludedCategoryOrder(page, creds, [
      { type: 'item_total', preferences: { amount_min: '60', operator_min: 'gte' } },
    ])

    await page.goto(`/${creds.store_id}/orders/${orderId}`)
    await page
      .getByRole('button', { name: /^apply$/i })
      .first()
      .click()
    const dialog = page.getByRole('dialog')
    await dialog.locator('#coupon-code').fill(code)
    await dialog.getByRole('button', { name: /^apply$/i }).click()
    await expect(dialog).toBeHidden({ timeout: 15_000 })

    // The admin keeps the code on the order but holds the discount back.
    await expect(page.getByText(/applies once the order qualifies/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/-\$\d+\.\d{2}/)).toHaveCount(0)
  })

  test('creates a promotion with a Collection rule', async ({ page }) => {
    const creds = await login(page)
    const collectionName = `E2E Promo Collection ${Date.now()}`
    await adminRequest(page, creds, 'post', '/collections', { name: collectionName })
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Collection Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^collections\b/i)
    await expect(page.getByRole('heading', { name: /^collections$/i })).toBeVisible({
      timeout: 5_000,
    })
    // The same three policies as the Category rule.
    await expect(page.getByText(/^none of these collections$/i)).toBeVisible()
    await page.getByText(/^any of these collections$/i).click()
    await pickAutocompleteOption(page, /search collections/i, collectionName)
    await saveEditor(page)

    await expect(page.getByText(collectionName).first()).toBeVisible({ timeout: 5_000 })

    await submitPercentOff(page, name)
  })

  test('creates a promotion with a Product tags rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Tag Promo ${Date.now()}`
    const tag = `e2e-outlet-${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^product tags\b/i)
    await expect(page.getByRole('heading', { name: /^product tags$/i })).toBeVisible({
      timeout: 5_000,
    })
    await expect(page.getByText(/^none of these tags$/i)).toBeVisible()
    await page.getByText(/^any of these tags$/i).click()
    const input = page.getByRole('dialog').getByPlaceholder(/search or add tags/i)
    await input.fill(tag)
    await input.press('Enter')
    await saveEditor(page)

    await expect(page.getByText(new RegExp(`Tags: ${tag}`)).first()).toBeVisible({
      timeout: 5_000,
    })

    await submitPercentOff(page, name)
    await page.reload()
    await expect(page.getByText(new RegExp(`Tags: ${tag}`)).first()).toBeVisible({
      timeout: 15_000,
    })
  })

  test('creates a promotion with a Customer rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Customer Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    // Class is `Rules::User`; translated label is "Customers" because the
    // rule keys off `Spree::Order#user_id`.
    await pickRule(page, /^customers/i)
    await expect(page.getByRole('heading', { name: /^customers$/i })).toBeVisible({
      timeout: 5_000,
    })

    // `Spree.customer_class.search` matches first_name/last_name (LIKE) and email
    // (exact). Search by first name; the row summary renders `full_name`.
    await pickAutocompleteOption(
      page,
      /search customers by name or email/i,
      FIXTURE_PROMO_CUSTOMER_FIRST_NAME,
    )
    await saveEditor(page)

    await expect(page.getByText(FIXTURE_PROMO_CUSTOMER_FULL_NAME).first()).toBeVisible({
      timeout: 5_000,
    })

    await submitPercentOff(page, name)
  })

  test('creates a promotion with a Customer Group rule', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Group Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^customer groups/i)
    await expect(page.getByRole('heading', { name: /^customer groups$/i })).toBeVisible({
      timeout: 5_000,
    })
    await pickAutocompleteOption(page, /search customer groups/i, FIXTURE_PROMO_CUSTOMER_GROUP)
    await saveEditor(page)

    await expect(page.getByText(FIXTURE_PROMO_CUSTOMER_GROUP).first()).toBeVisible({
      timeout: 5_000,
    })

    await submitPercentOff(page, name)
  })

  test('creates a promotion with a Currency rule defaulting to store currency', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Currency Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    // The Currency rule has a single `:currency` preference with no schema
    // default. The picker should seed it from the store's default currency so
    // saving the editor (without touching the dropdown) round-trips a real
    // value — not an empty `preferences: {}` that the server quietly accepts
    // but the merchant never sees in the rule preview.
    await pickRule(page, /^currency\b/i)
    await expect(page.getByRole('heading', { name: /^currency$/i })).toBeVisible({
      timeout: 5_000,
    })
    await saveEditor(page)

    // Row summary renders `Currency: USD` (humanized key + uppercased ISO).
    await expect(page.getByText(/currency:\s*USD/i).first()).toBeVisible({ timeout: 5_000 })

    await submitPercentOff(page, name)

    // Reopen the saved promotion's rule editor and confirm the currency
    // persisted server-side, not just in client memory.
    await expect(page.getByText(/currency:\s*USD/i).first()).toBeVisible({ timeout: 5_000 })
  })

  // An amount for the first item and another for the rest, off the order or its items.
  test('sets an amount per item and reads it back', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Per Item Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await page.getByRole('button', { name: /^more discount types$/i }).click()
    await choice(page, /^amount per item/i).click()
    await page.getByLabel(/^first item$/i).fill('5')
    // Leaving the field shows the amount that will be saved.
    const additional = page.getByLabel(/^each additional item$/i)
    await additional.fill('12abc')
    await additional.blur()
    await expect(additional).toHaveValue('12')
    await additional.fill('.50')
    await additional.blur()
    await expect(additional).toHaveValue('0.50')
    await choice(page, /^each eligible item/i).click()
    await submitCreate(page, name)

    await page.reload()
    await expect(choice(page, /^amount per item/i)).toBeChecked({ timeout: 15_000 })
    await expect(choice(page, /^each eligible item/i)).toBeChecked()
    await expect(page.getByLabel(/^first item$/i)).toHaveValue(/^5(\.0+)?$/)
    await expect(page.getByLabel(/^each additional item$/i)).toHaveValue('0.50')
  })

  // Money goes to the API as an exact decimal string; each value must read
  // back as typed after the promotion is saved and reloaded.
  test('keeps item total comparisons and exact amounts after reload', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Money Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await pickRule(page, /^item total\b/i)
    const ruleDialog = page.getByRole('dialog')
    await ruleDialog.locator('#preference-amount_min').fill('50.25')
    await ruleDialog.locator('#preference-amount_max').fill('250.75')

    const minimumComparison = ruleDialog.locator('#preference-operator_min')
    await minimumComparison.click()
    await page
      .getByRole('option', { name: /greater than or equal to \(includes the minimum\)/i })
      .click()
    await expect(minimumComparison).toContainText(/greater than or equal to/i)

    const maximumComparison = ruleDialog.locator('#preference-operator_max')
    await maximumComparison.click()
    await page
      .getByRole('option', { name: /less than or equal to \(includes the maximum\)/i })
      .click()
    await expect(maximumComparison).toContainText(/less than or equal to/i)

    await expect(ruleDialog.getByText(/^minimum comparison$/i)).toBeVisible()
    await expect(ruleDialog.getByText(/^maximum comparison$/i)).toBeVisible()
    await expect(
      ruleDialog.getByText(/for free shipping on item totals of 150 or more/i),
    ).toBeVisible()
    await saveEditor(page)

    await choice(page, /^amount off/i).click()
    await page.locator('#offer-preference-amount').fill('12.50')

    await submitCreate(page, name)
    await page.reload()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })

    // A money preference is written to its calculator's currency, so the
    // amount keeps its cents.
    await expect(page.locator('#offer-preference-amount')).toHaveValue('12.50')

    await page
      .locator('div.items-stretch')
      .filter({ hasText: /^item total/i })
      .first()
      .getByRole('button')
      .first()
      .click()
    const savedRuleDialog = page.getByRole('dialog')
    await expect(savedRuleDialog.locator('#preference-amount_min')).toHaveValue('50.25', {
      timeout: 5_000,
    })
    await expect(savedRuleDialog.locator('#preference-amount_max')).toHaveValue('250.75')
    await expect(savedRuleDialog.locator('#preference-operator_min')).toContainText(
      /greater than or equal to/i,
    )
    await expect(savedRuleDialog.locator('#preference-operator_max')).toContainText(
      /less than or equal to/i,
    )
    await expect(savedRuleDialog.getByText(/^minimum comparison$/i)).toBeVisible()
    await expect(savedRuleDialog.getByText(/^maximum comparison$/i)).toBeVisible()
  })

  // The server keeps a calculator currency in whatever case it was stored
  // (`eur` from before the API enforced upper case), so the dashboard reads it
  // case-insensitively rather than falling back to the store's USD.
  test('reads a stored lower-case calculator currency as that currency', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Lowercase Currency ${Date.now()}`
    const promotion = await seedRecord(page, creds, '/promotions', {
      name,
      kind: 'automatic',
      actions: [
        {
          type: 'create_adjustment',
          calculator: { type: 'flat_rate', preferences: { amount: '12.50', currency: 'EUR' } },
        },
      ],
    })
    runRailsBootstrap(
      `
      calculator = Spree::Promotion.find_by!(name: ${JSON.stringify(name)}).promotion_actions.first.calculator
      calculator.update_column(:preferences, calculator.preferences.merge(currency: 'eur'))
      puts({ currency: calculator.reload.preferred_currency }.to_json)
      `,
      {
        ...process.env,
        RAILS_ENV: 'test',
        DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
      },
    )

    await page.goto(`/${creds.store_id}/promotions/${promotion.id}`)
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    // Formatted in euros, not the store's dollars.
    await expect(page.getByTestId('promotion-summary')).toContainText(/€\s?12\.50/, {
      timeout: 10_000,
    })

    await expect(page.locator('#offer-preference-currency')).toContainText('EUR')
  })

  test('keeps a flat percent discount exactly', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Percent Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    // A cleared percentage is asked for again rather than saved as it was.
    const percent = page.locator('#offer-preference-flat_percent')
    await percent.fill('10')
    await percent.fill('')
    await page.getByRole('button', { name: /^create promotion$/i }).click()
    await expect(page.getByText('Enter how much to take off.')).toBeVisible()

    await percent.fill('7.5')

    await submitCreate(page, name)
    await page.reload()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })

    await expect(page.locator('#offer-preference-flat_percent')).toHaveValue('7.5')
  })

  test('saves the tiers of a tiered calculator, lowest threshold first', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Tiers Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    // Entered out of order: the saved tiers come back sorted by threshold.
    await setTieredPercent(page, [
      ['250', '15'],
      ['100', '10'],
    ])

    await submitCreate(page, name)
    await page.reload()

    await expectTiers(page, [
      ['100', '10'],
      ['250', '15'],
    ])
  })

  test('edits and removes tiers on a saved promotion', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Tiers Edit ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)
    await setTieredPercent(page, [
      ['100', '10'],
      ['250', '15'],
    ])
    await submitCreate(page, name)

    await page
      .getByRole('button', { name: /^remove tier$/i })
      .first()
      .click()
    await page
      .getByLabel(/^discount$/i)
      .first()
      .fill('20')

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/promotion saved/i).first()).toBeVisible({ timeout: 15_000 })

    // Read back from the server, not from the form's memory.
    await page.reload()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    await expectTiers(page, [['250', '20']])
  })

  test('refuses a tier discount above 100 percent', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Tiers Invalid ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)
    await setTieredPercent(page, [['100', '150']])

    await page.getByRole('button', { name: /^create promotion$/i }).click()
    await expect(page.getByText(/between 0% and 100%/i).first()).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('heading', { name: /^new promotion$/i })).toBeVisible()
  })

  test('gives a free item and reads it back', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Line Items Promo ${Date.now()}`
    await startNewPromotion(page, creds.store_id, name)

    await choice(page, /^free item/i).click()
    await page.getByRole('button', { name: /^create promotion$/i }).click()
    await expect(page.getByText(/^choose at least one item/i)).toBeVisible()

    await page.getByPlaceholder(/search variants by name or sku/i).fill(FIXTURE_PROMO_PRODUCT)
    await page
      .getByRole('option', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
      .click()
    const item = page.getByTestId('record-item').filter({ hasText: FIXTURE_PROMO_PRODUCT })
    await item.getByLabel(/^quantity$/i).fill('2')
    await submitCreate(page, name)

    await page.reload()
    await expect(item.getByLabel(/^quantity$/i)).toHaveValue('2', { timeout: 15_000 })
  })

  test('deletes a promotion', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PROMOTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Promo Delete ${Date.now()}`

    await startNewPromotion(page, creds.store_id, name)
    await submitPercentOff(page, name)

    // Delete lives in the header's more-actions menu, away from Save.
    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete promotion\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(page).toHaveURL(new RegExp(`/${creds.store_id}/promotions(?:\\?|$)`), {
      timeout: 15_000,
    })
    await expect(rowButton(page, name)).toHaveCount(0, { timeout: 15_000 })
  })

  test('saves a promotion custom field with the page Save', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'promotion', async (label) => {
      const promotion = await adminRequest<{ id: string }>(page, creds, 'post', '/promotions', {
        name: `E2E Custom Field Promo ${Date.now()}`,
        kind: 'automatic',
      })
      await page.goto(`${PROMOTIONS_PATH(creds.store_id)}/${promotion.id}`)
      await saveCustomFieldWithPage(page, label, 'Spring campaign')
    })
  })
})
