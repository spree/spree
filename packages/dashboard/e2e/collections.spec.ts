import { expect, type Page, test } from '@playwright/test'
import {
  deleteCatalogPickerProducts,
  FIXTURE_PROMO_PRODUCT,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  seedCatalogPickerProducts,
} from './helpers'

const COLLECTIONS_PATH = (storeId: string) => `/${storeId}/products/collections`
const CTA = /new collection/i

/**
 * Create a collection through the full-page "New collection" form. The create
 * route navigates to the edit page on success; this returns with that page
 * fully settled so a caller can edit fields without racing the hydration
 * effect (which resets the form whenever the source row refetches while the
 * form is clean).
 */
async function createCollection(page: Page, name: string) {
  await page.getByRole('button', { name: CTA }).click()
  await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

  await page.locator('#collection-name').fill(name)
  await page.getByRole('button', { name: /^save$/i }).click()

  // The edit page's heading renders from the persisted row, so waiting on it
  // (rather than on the input) confirms the refetch has already landed.
  await expect(page.getByRole('heading', { name, level: 1 })).toBeVisible({ timeout: 15_000 })
  await expect(page.locator('#collection-name')).toHaveValue(name)
}

test.describe('collections management', () => {
  test('creates a manual collection', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Collection ${Date.now()}`
    await createCollection(page, name)

    await page.goto(COLLECTIONS_PATH(creds.store_id))
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })
  })

  // Filled by the probes in src/testing/slot-probes.tsx.
  test('renders the plugin slots on the create and edit pages', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByText('Slot probe: collection.form_main (new)')).toBeVisible()
    await expect(page.getByText('Slot probe: collection.form_sidebar (new)')).toBeVisible()

    await page.locator('#collection-name').fill(`E2E Slots ${Date.now()}`)
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText('Slot probe: collection.form_main (edit)')).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('Slot probe: collection.form_sidebar (edit)')).toBeVisible()
  })

  test('edits the name and default sorting', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    const original = `E2E Sort ${Date.now()}`
    await createCollection(page, original)

    const renamed = `${original} Renamed`
    await page.locator('#collection-name').fill(renamed)

    // Default sorting starts at "Manual"; switch it to best selling.
    await page.locator('#collection-sort-order').click()
    await page.getByRole('option', { name: /^best selling$/i }).click()
    await expect(page.locator('#collection-sort-order')).toHaveText(/best selling/i)

    await page.getByRole('button', { name: /^save$/i }).click()

    // The page heading re-renders from the saved row, so it flipping to the new
    // name is the signal the update round-tripped (and the sort came with it).
    await expect(page.getByRole('heading', { name: renamed, level: 1 })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.locator('#collection-sort-order')).toHaveText(/best selling/i)

    // The index shows the new name. Match it exactly — `rowButton` anchors on a
    // prefix, and `renamed` starts with `original`, so a prefix check for the
    // old name would still match the renamed row.
    await page.goto(COLLECTIONS_PATH(creds.store_id))
    await expect(rowButton(page, renamed)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: new RegExp(`^${original}$`) })).toHaveCount(0)
  })

  test('adds and removes a product on a collection', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Members ${Date.now()}`
    await createCollection(page, name)

    // Fresh collection: the products panel shows its empty state.
    await expect(page.getByText(/no products in this collection yet/i)).toBeVisible({
      timeout: 15_000,
    })

    // Open the picker sheet, search for the seeded product, select it, confirm.
    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to collection/i })).toBeVisible()

    // Search is debounced + async; wait for the matching option to render
    // before selecting it.
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()

    const confirm = picker.getByRole('button', { name: /^add 1$/i })
    await expect(confirm).toBeEnabled({ timeout: 15_000 })
    await confirm.click()

    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await expect(productRow).toBeVisible({ timeout: 15_000 })

    // Staged, not yet written — the badge says so, and Save is what persists.
    await expect(productRow.getByText(/^new$/i)).toBeVisible()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(productRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })

    await page.reload()
    await expect(productRow).toBeVisible({ timeout: 15_000 })

    // Removing stages too — no confirm, because Save is the confirmation.
    await productRow.getByRole('button', { name: /remove from collection/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/no products in this collection yet/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  test('bulk-removes selected products on Save, discardable until then', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Bulk Remove ${Date.now()}`
    await createCollection(page, name)

    // Curate one product so there is something to select.
    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()

    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await expect(productRow).toBeVisible({ timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(productRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })

    // Selecting a row swaps the "Add products" CTA for the bulk remove button.
    const card = page.locator('#root')
    await productRow.getByRole('checkbox').check()
    await card.getByRole('button', { name: /^remove$/i }).click()

    // Staged, not written: Discard rolls it back with the rest of the form.
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()
    await expect(page.getByText(/^unsaved changes$/i)).toBeVisible()
    await page.getByRole('button', { name: /^discard$/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toHaveCount(0)
    await expect(page.getByText(/^unsaved changes$/i)).toHaveCount(0)
    await expect(productRow).toBeVisible()

    // Staging it again and saving is what actually removes it.
    await productRow.getByRole('checkbox').check()
    await card.getByRole('button', { name: /^remove$/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/no products in this collection yet/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  test('publishes on every active channel and keeps an unchecked one off', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })
    const name = `E2E Publishing ${Date.now()}`
    await page.locator('#collection-name').fill(name)

    // A new collection starts on every active channel, as the server would.
    await expect(page.getByText(/visible to customers now/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('heading', { name, level: 1 })).toBeVisible({ timeout: 15_000 })

    // Uncheck the first channel it is published on.
    await page.getByRole('button', { name: /^manage$/i }).click()
    const sheet = page.getByRole('dialog')
    const published = sheet
      .getByRole('button')
      .filter({ has: page.getByRole('checkbox', { checked: true }) })
    const channelName = ((await published.first().textContent()) ?? '').trim()
    await published.first().click()
    await sheet.getByRole('button', { name: /^done$/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })

    await page.reload()
    await page.getByRole('button', { name: /^manage$/i }).click()
    await expect(
      page.getByRole('dialog').getByRole('button', { name: channelName }).getByRole('checkbox'),
    ).not.toBeChecked({ timeout: 15_000 })
  })

  test('rules pick products, hand-picks stay and exclusions keep products out', async ({
    page,
  }) => {
    const creds = await login(page)
    const handPicked = `E2E Hand Picked ${Date.now()}`
    const productIds = await seedCatalogPickerProducts(
      page,
      creds.store_id,
      handPicked,
      creds.accessToken,
      1,
    )

    try {
      await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)
      await createCollection(page, `E2E Rules ${Date.now()}`)

      // Price under 50 (the promo product is 19.99)…
      await page.getByRole('button', { name: /add rule/i }).click()
      await page
        .getByRole('combobox', { name: /^rule$/i })
        .first()
        .click()
      await page.getByRole('option', { name: /^price$/i }).click()
      await page
        .getByRole('combobox', { name: /^condition$/i })
        .first()
        .click()
      await page.getByRole('option', { name: /^is less than$/i }).click()
      await page.locator('#collection-rule-value-0').fill('50')

      // …and a title naming it.
      await page.getByRole('button', { name: /add rule/i }).click()
      await page
        .getByRole('combobox', { name: /^rule$/i })
        .nth(1)
        .click()
      await page.getByRole('option', { name: /^title$/i }).click()
      await page.locator('#collection-rule-value-1').fill(FIXTURE_PROMO_PRODUCT)

      await page.getByRole('button', { name: /^save$/i }).click()
      const ruleRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      await expect(ruleRow).toBeVisible({ timeout: 15_000 })

      // Hand-pick a product the rules don't match: it stays alongside them.
      await page.getByRole('button', { name: /add products/i }).click()
      const picker = page.getByRole('dialog')
      await picker.getByRole('searchbox').fill(handPicked)
      const option = picker.getByRole('button', { name: new RegExp(handPicked, 'i') }).first()
      await expect(option).toBeVisible({ timeout: 15_000 })
      await option.click()
      await picker.getByRole('button', { name: /^add 1$/i }).click()
      await page.getByRole('button', { name: /^save$/i }).click()
      const pickedRow = page.getByRole('row', { name: new RegExp(handPicked, 'i') })
      await expect(pickedRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })
      await page.reload()
      await expect(pickedRow).toBeVisible({ timeout: 15_000 })
      await expect(ruleRow).toBeVisible()

      // Only the rule-matched row offers Exclude, and says what it does;
      // only the hand-picked one can be removed.
      await expect(pickedRow.getByRole('button', { name: /^exclude/i })).toHaveCount(0)
      await expect(
        pickedRow.getByRole('button', { name: /^remove from collection$/i }),
      ).toHaveCount(1)
      await expect(ruleRow.getByRole('button', { name: /^remove from collection$/i })).toHaveCount(
        0,
      )
      await ruleRow.getByRole('button', { name: /^exclude/i }).hover()
      await expect(
        page.getByText(/keeps it out, even when the rules match it again/i),
      ).toBeVisible()

      // Exclude the rule-matched product: it leaves now and is listed as excluded.
      await ruleRow.getByRole('button', { name: /^exclude/i }).click()
      await page
        .getByRole('alertdialog')
        .or(page.getByRole('dialog'))
        .getByRole('button', { name: /^exclude$/i })
        .click()
      // Only membership rows offer Exclude, and only exclusion rows offer Remove exclusion.
      await expect(
        page.getByRole('button', {
          name: new RegExp(`^remove exclusion of .*${FIXTURE_PROMO_PRODUCT}`, 'i'),
        }),
      ).toBeVisible({ timeout: 15_000 })
      await expect(
        page.getByRole('button', { name: new RegExp(`^exclude .*${FIXTURE_PROMO_PRODUCT}`, 'i') }),
      ).toHaveCount(0)

      // Lifting the exclusion empties the list, and the rules bring the
      // product back without a reload.
      await page.getByRole('button', { name: /^remove exclusion of/i }).click()
      await page
        .getByRole('alertdialog')
        .or(page.getByRole('dialog'))
        .getByRole('button', { name: /^remove exclusion$/i })
        .click()
      await expect(page.getByText(/^excluded products/i)).toHaveCount(0, { timeout: 15_000 })
      await expect(ruleRow).toBeVisible({ timeout: 20_000 })
    } finally {
      await deleteCatalogPickerProducts(page, creds.store_id, creds.accessToken, productIds)
    }
  })

  test('gives each rule kind its own control', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)
    const name = `E2E Rule Kinds ${Date.now()}`
    await createCollection(page, name)

    // A switch for "On sale", a number of days for "Recently published", tags for a tag rule.
    await page.getByRole('button', { name: /add rule/i }).click()
    const ruleKind = page.getByRole('combobox', { name: /^rule$/i }).first()
    await ruleKind.click()
    await page.getByRole('option', { name: /on sale/i }).click()
    await expect(page.getByRole('switch', { name: /^on sale$/i })).toBeChecked()
    await ruleKind.click()
    await page.getByRole('option', { name: /recently published/i }).click()
    await expect(page.getByRole('spinbutton', { name: /published within/i })).toHaveValue('30')
    await ruleKind.click()
    await page.getByRole('option', { name: /^tag/i }).click()

    const tags = page.getByPlaceholder(/pick tags/i)
    await tags.fill('summer')
    await tags.press('Enter')

    // An "On sale" rule is its switch and a currency: it saves without a value.
    await page.getByRole('button', { name: /add rule/i }).click()
    await page
      .getByRole('combobox', { name: /^rule$/i })
      .nth(1)
      .click()
    await page.getByRole('option', { name: /on sale/i }).click()
    await expect(page.getByText(/^currency$/i)).toBeVisible()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })

    await page.reload()
    await expect(page.getByText('summer', { exact: true })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('switch', { name: /^on sale$/i })).toBeChecked()
  })

  test('refuses a price rule without an amount', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)
    await createCollection(page, `E2E Bad Price ${Date.now()}`)

    await page.getByRole('button', { name: /add rule/i }).click()
    await page
      .getByRole('combobox', { name: /^rule$/i })
      .first()
      .click()
    await page.getByRole('option', { name: /^price$/i }).click()
    // A number input only takes numbers; an empty one is what reaches the form.
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(page.getByText(/value is required/i)).toBeVisible()
    await expect(page.locator('#collection-rule-value-0')).toHaveAttribute('aria-invalid', 'true')
  })

  test('deletes a collection', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, COLLECTIONS_PATH(creds.store_id), CTA)

    const name = `E2E Delete ${Date.now()}`
    await createCollection(page, name)
    await page.goto(COLLECTIONS_PATH(creds.store_id))
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    // Scope to the dialog — the row menu also carries a "Delete" item.
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, name)).toHaveCount(0, { timeout: 15_000 })
  })
})
