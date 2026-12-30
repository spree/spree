import { expect, type Page, test } from '@playwright/test'
import {
  addQuantityBreak,
  csvFile,
  deleteCatalogPickerProducts,
  FIXTURE_CATALOG_PICKER_PRODUCT_COUNT,
  FIXTURE_CATALOG_PICKER_PRODUCT_PREFIX,
  FIXTURE_PROMO_PRODUCT,
  FIXTURE_PROMO_SKU,
  gotoIndex,
  login,
  seedCatalogPickerProducts,
} from './helpers'

const CATALOGS_PATH = (storeId: string) => `/${storeId}/products/catalogs`
const CTA = /add catalog/i

// New catalog is a full-window wizard dialog — Details, Audience, Products,
// Pricing, Review — that writes nothing until Create on the last step.
async function createCatalog(page: Page, name: string) {
  await page.getByRole('button', { name: CTA }).click()

  const wizard = page.getByRole('dialog')
  await expect(wizard.getByRole('heading', { name: /new catalog/i })).toBeVisible()
  await wizard.locator('#catalog-name').fill(name)

  // Audience, Products and Pricing are all answered by their defaults: no
  // audience, no assortment and base prices are each a legitimate agreement.
  //
  // Each step is confirmed from the rail before the next click: Next and
  // Create occupy the same slot in the footer, so clicking without knowing
  // where the wizard is submits the form a step early.
  const onStep = (label: RegExp) =>
    expect(wizard.getByRole('button', { name: label })).toHaveAttribute('aria-current', 'step')

  await onStep(/^details$/i)
  for (const step of [/^audience$/i, /^products$/i, /^pricing$/i, /^review$/i]) {
    await wizard.getByRole('button', { name: /^next$/i }).click()
    await onStep(step)
  }

  // `noWaitAfter`: Create closes the dialog and navigates, and a click that
  // waits for its own element to settle races that teardown. The outcome is
  // what matters, and the next assertion is the one that proves it.
  await wizard.getByRole('button', { name: /create catalog/i }).click({ noWaitAfter: true })

  // On success the dialog closes onto the new catalog's detail page.
  await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
}

async function saveCatalog(page: Page) {
  await page
    .getByRole('main')
    .getByRole('button', { name: /^save$/i })
    .first()
    .click()
}

// The catalog detail page saves in one shot: settings and staged product
// changes flush together from the header Save, same as the price list editor.
test.describe('catalogs', () => {
  test('creates a catalog', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog ${Date.now()}`
    await createCatalog(page, name)

    await page.goto(CATALOGS_PATH(creds.store_id))
    await expect(page.getByText(name)).toBeVisible({ timeout: 15_000 })
  })

  // A wizard holds several steps of work, so dismissing it is not the cheap
  // action it is for an ordinary dialog.
  test('confirms before Escape discards a part-filled wizard', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)
    await page.getByRole('button', { name: CTA }).click()

    await expect(page.getByRole('heading', { name: /new catalog/i })).toBeVisible()
    const draftName = `Escape guard ${Date.now()}`
    await page.locator('#catalog-name').fill(draftName)

    // Escape asks rather than closing, and keeping the draft leaves the work
    // exactly where it was.
    await page.keyboard.press('Escape')
    const confirmDialog = page
      .getByRole('dialog')
      .filter({ has: page.getByRole('heading', { name: /discard this draft/i }) })
    await expect(confirmDialog).toBeVisible()
    await confirmDialog.getByRole('button', { name: /keep editing/i }).click()
    await expect(page.getByRole('heading', { name: /new catalog/i })).toBeVisible()
    // Keeping the draft has to keep the draft, not just the dialog.
    await expect(page.locator('#catalog-name')).toHaveValue(draftName)

    // Discarding is still one Escape and one confirmation away.
    await page.keyboard.press('Escape')
    await confirmDialog.getByRole('button', { name: /^discard$/i }).click()
    await expect(page.getByRole('heading', { name: /new catalog/i })).toBeHidden({
      timeout: 15_000,
    })
  })

  // Nothing typed, nothing to lose: the wizard should not nag on the way out.
  test('closes an untouched wizard without asking', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)
    await page.getByRole('button', { name: CTA }).click()

    await expect(page.getByRole('heading', { name: /new catalog/i })).toBeVisible()

    await page.keyboard.press('Escape')
    await expect(page.getByRole('heading', { name: /new catalog/i })).toBeHidden({
      timeout: 15_000,
    })
  })

  test('stages product membership and persists it on Save', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Products ${Date.now()}`
    await createCatalog(page, name)

    // Fresh catalog: the products card shows its empty state.
    await expect(page.getByText(/no products in this catalog yet/i)).toBeVisible({
      timeout: 15_000,
    })

    // Stage a product through the picker sheet — it renders immediately with
    // the "New" badge but is not persisted yet.
    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to catalog/i })).toBeVisible()
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(picker).toBeHidden({ timeout: 15_000 })

    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await expect(productRow).toBeVisible({ timeout: 15_000 })
    await expect(productRow.getByText(/^new$/i)).toBeVisible()

    // Save flushes the staged addition; the badge disappears once the row
    // comes back from the server.
    await saveCatalog(page)
    await expect(productRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })

    // Reload and prove the membership actually persisted.
    await page.reload()
    await expect(productRow).toBeVisible({ timeout: 15_000 })

    // Removing marks the row (restore stays available) and only Save makes
    // it real.
    await productRow.getByRole('button', { name: /remove from catalog/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()

    // A product staged for removal is re-pickable — the picker must not lock
    // it as "already added", or the row's restore arrow is the only way back.
    await page.getByRole('button', { name: /add products/i }).click()
    const rePicker = page.getByRole('dialog')
    await rePicker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const reOption = rePicker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(reOption).toBeEnabled({ timeout: 15_000 })
    await reOption.click()
    await rePicker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(rePicker).toBeHidden({ timeout: 15_000 })
    // Re-picking cancels the removal rather than staging a duplicate.
    await expect(productRow.getByRole('button', { name: /restore/i })).toHaveCount(0)
    await expect(productRow).toHaveCount(1)

    // Remove it again, for real this time.
    await productRow.getByRole('button', { name: /remove from catalog/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()

    await saveCatalog(page)
    await expect(page.getByText(/no products in this catalog yet/i)).toBeVisible({
      timeout: 15_000,
    })

    // Reload and prove the removal persisted too.
    await page.reload()
    await expect(page.getByText(/no products in this catalog yet/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  // An owned price list prices the catalog's assortment and nothing else, so
  // the spreadsheet has to open on the products the catalog actually holds —
  // and drop the ones on their way out.
  test('prices the assortment, and omits a product staged for removal', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Prices ${Date.now()}`
    await createCatalog(page, name)

    // Products first, then pricing — the order a merchant works in.
    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to catalog/i })).toBeVisible()
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(picker).toBeHidden({ timeout: 15_000 })

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /prices i enter for this catalog/i }).click()
    await saveCatalog(page)

    // The list is created by Save and seeded from the assortment, so the
    // spreadsheet opens on a priceable row rather than empty.
    //
    // `.first()`: the button sits on the pricing card and on the products
    // card — pricing the rows being priced belongs there too — and both open
    // this one grid.
    const openPrices = page.getByRole('button', { name: /^enter prices$/i }).first()
    await expect(openPrices).toBeVisible({ timeout: 15_000 })
    await openPrices.click()
    const grid = page.getByRole('dialog')
    const cell = grid.getByLabel(/^price for/i).first()
    await expect(cell).toBeVisible({ timeout: 15_000 })

    // Entering a price has to reach the assortment rows behind the grid: they
    // carry what the agreement charges, so closing onto the old amount is the
    // merchant being shown a price that is no longer true.
    // The grid is a spreadsheet: a cell is read-only until it is opened for
    // editing, which is a double click, exactly as a merchant does it.
    await cell.dblclick()
    await cell.fill('12.34')
    await cell.press('Enter')

    // Save is disabled until the grid registers the edit, and it disables
    // again once the write lands — which is also what tells us the close
    // below will not be caught by the unsaved-changes guard.
    const savePrices = grid.getByRole('button', { name: /^save prices$/i })
    await expect(savePrices).toBeEnabled({ timeout: 15_000 })
    await savePrices.click()
    await expect(savePrices).toBeDisabled({ timeout: 15_000 })

    await grid.getByRole('button', { name: /^close$/i }).click()
    await expect(grid).toBeHidden({ timeout: 15_000 })

    await expect(page.getByText('$12.34')).toBeVisible({ timeout: 15_000 })

    // Staging the product for removal takes it out of the grid: its prices
    // survive until Save, but pricing something on its way out is wasted work.
    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await productRow.getByRole('button', { name: /remove from catalog/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()

    await openPrices.click()
    const emptyGrid = page.getByRole('dialog')
    await expect(emptyGrid.getByLabel(/^price for/i)).toHaveCount(0, { timeout: 15_000 })
  })

  // The rows land in the price list the catalog owns, and that list has no
  // page of its own — the price lists index leaves it out. So the finished
  // wizard has to come back to the catalog, not to the list behind it.
  test('returns to the catalog after importing its prices', async ({ page }) => {
    // Upload + background row processing legitimately take a while.
    test.setTimeout(180_000)

    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog CSV ${Date.now()}`
    await createCatalog(page, name)

    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to catalog/i })).toBeVisible()
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(picker).toBeHidden({ timeout: 15_000 })

    // Import only appears once the agreement prices by hand and Save has
    // created the list the rows go into.
    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /prices i enter for this catalog/i }).click()
    await saveCatalog(page)

    const importButton = page.getByRole('button', { name: /^import$/i })
    await expect(importButton).toBeVisible({ timeout: 15_000 })
    await importButton.click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile(['sku,currency,min_quantity,price', `${FIXTURE_PROMO_SKU},USD,1,19.50`]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await page.getByRole('button', { name: /start import/i }).click()
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })

    await page.getByRole('button', { name: /^view price list prices$/i }).click()

    // Back on the catalog — not on the owned list's page — carrying the
    // amount the file set.
    await expect(page).toHaveURL(/\/products\/catalogs\//, { timeout: 15_000 })
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText('$19.50')).toBeVisible({ timeout: 15_000 })
  })

  // An automatic agreement is a percentage plus the quantity it starts at.
  // Both have to survive a reload, and a second Save must not fail on the
  // rule the first one wrote
  // (docs/plans/6.0-price-list-automatic-pricing.md).
  test('keeps the percentage and its quantity threshold across saves', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Volume ${Date.now()}`
    await createCatalog(page, name)

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /percentage off/i }).click()
    await page.locator('#catalog-adjustment-magnitude').fill('10')
    await page.locator('#catalog-minimum-quantity').fill('10')
    await saveCatalog(page)

    await page.reload()
    await expect(page.locator('#catalog-adjustment-magnitude')).toHaveValue('10', {
      timeout: 15_000,
    })
    await expect(page.locator('#catalog-minimum-quantity')).toHaveValue('10')

    // Saving again re-sends the same rule; it must update the row rather
    // than try to add a second of its kind.
    await page.locator('#catalog-adjustment-magnitude').fill('20')
    await saveCatalog(page)
    await page.reload()
    await expect(page.locator('#catalog-adjustment-magnitude')).toHaveValue('20', {
      timeout: 15_000,
    })
    await expect(page.locator('#catalog-minimum-quantity')).toHaveValue('10')
  })

  // A percentage can step by quantity: each band is a row under the
  // percentage, and the bands are what a reload shows
  // (docs/plans/6.0-volume-pricing.md).
  test('keeps the percentage quantity tiers across saves', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Bands ${Date.now()}`
    await createCatalog(page, name)

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /percentage off/i }).click()
    await page.locator('#catalog-adjustment-magnitude').fill('10')
    await page.getByRole('button', { name: /^add quantity tier$/i }).click()
    await page.getByLabel(/^from quantity$/i).fill('50')
    // `.last()`: the magnitude field above the tiers is a percentage too.
    await page
      .getByLabel(/^percentage$/i)
      .last()
      .fill('20')
    await saveCatalog(page)

    await page.reload()
    await expect(page.getByLabel(/^from quantity$/i)).toHaveValue('50', { timeout: 15_000 })
    await expect(page.getByLabel(/^percentage$/i).last()).toHaveValue('20')
  })

  // A variant with quantity breaks says so in the priced assortment: the
  // count is a badge, the ladder is on hover, and so is the reminder that
  // fixed tiers set the price whatever the catalog's percentage says.
  test("shows a variant's ladder on the assortment with the fixed-tiers note", async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Ladder ${Date.now()}`
    await createCatalog(page, name)

    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to catalog/i })).toBeVisible()
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(picker).toBeHidden({ timeout: 15_000 })

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /prices i enter for this catalog/i }).click()
    await saveCatalog(page)

    const openPrices = page.getByRole('button', { name: /^enter prices$/i }).first()
    await expect(openPrices).toBeVisible({ timeout: 15_000 })
    await openPrices.click()
    const grid = page.getByRole('dialog')
    const cell = grid.getByLabel(/^price for/i).first()
    await expect(cell).toBeVisible({ timeout: 15_000 })
    await cell.dblclick()
    await cell.fill('12.34')
    await cell.press('Enter')

    await addQuantityBreak(grid, '24', '10.00')

    const savePrices = grid.getByRole('button', { name: /^save prices$/i })
    await expect(savePrices).toBeEnabled({ timeout: 15_000 })
    await savePrices.click()
    await expect(savePrices).toBeDisabled({ timeout: 15_000 })
    await grid.getByRole('button', { name: /^close$/i }).click()
    await expect(grid).toBeHidden({ timeout: 15_000 })

    const badge = page.getByRole('button', { name: /\+1 tier$/i })
    await expect(badge).toBeVisible({ timeout: 15_000 })
    await badge.hover()
    await expect(page.getByText('$10.00')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/percentage adjustment does not apply here/i)).toBeVisible()
  })

  // The threshold survives a switch away from automatic pricing, where its
  // field is no longer rendered. Judging it then would block Save over
  // something the merchant cannot see or correct. The input refuses letters
  // on its own, so the value that gets here is a number the rule still
  // rejects — zero gates nothing.
  test('does not judge the quantity once the agreement prices by hand', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Switch ${Date.now()}`
    await createCatalog(page, name)

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /percentage off/i }).click()
    await page.locator('#catalog-adjustment-magnitude').fill('10')
    await page.locator('#catalog-minimum-quantity').fill('0')

    await page.locator('#catalog-pricing-mode').click()
    await page.getByRole('option', { name: /prices i enter for this catalog/i }).click()
    await expect(page.locator('#catalog-minimum-quantity')).toHaveCount(0)

    await saveCatalog(page)

    // Saved: the list exists, so the price spreadsheet is reachable — from the
    // pricing card and from the assortment rows alike.
    await expect(page.getByRole('button', { name: /^enter prices$/i }).first()).toBeVisible({
      timeout: 15_000,
    })
  })

  // The order minimums stage like everything else on the page: nothing is
  // written until Save, and Discard is the undo.
  test('stages an order minimum and persists it on Save', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Minimum ${Date.now()}`
    await createCatalog(page, name)

    await page.getByRole('button', { name: /^add$/i }).first().click()
    await page.getByLabel(/minimum amount/i).fill('500')

    // Still unsaved: a reload before Save must lose it.
    await page.reload()
    await expect(page.getByLabel(/minimum amount/i)).toHaveCount(0, { timeout: 15_000 })

    await page.getByRole('button', { name: /^add$/i }).first().click()
    await page.getByLabel(/minimum amount/i).fill('500')
    await saveCatalog(page)

    await page.reload()
    await expect(page.getByLabel(/minimum amount/i)).toHaveValue('500.00', { timeout: 15_000 })
  })

  // A product's minimum and multiple save as one pair, so editing one has to
  // carry the other along or Save clears it.
  test("keeps a product's order multiple when only its minimum is edited", async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Terms ${Date.now()}`
    await createCatalog(page, name)

    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    await picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
      .click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()
    await expect(picker).toBeHidden({ timeout: 15_000 })

    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    const minimum = productRow.getByLabel(/^minimum order quantity$/i)
    const multiple = productRow.getByLabel(/^order multiple$/i)
    await minimum.fill('3')
    await multiple.fill('3')
    await saveCatalog(page)
    await expect(productRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })

    await page.reload()
    await expect(minimum).toHaveValue('3', { timeout: 15_000 })
    await minimum.fill('6')
    await expect(multiple).toHaveValue('3')
    await saveCatalog(page)
    await expect(page.getByText(/catalog updated/i)).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expect(minimum).toHaveValue('6', { timeout: 15_000 })
    await expect(multiple).toHaveValue('3')
  })

  test('renames a catalog from the header Save', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

    const name = `E2E Catalog Rename ${Date.now()}`
    await createCatalog(page, name)

    const renamed = `${name} v2`
    await page.locator('#catalog-name').fill(renamed)
    await saveCatalog(page)
    await expect(page.getByRole('heading', { name: renamed })).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expect(page.locator('#catalog-name')).toHaveValue(renamed, { timeout: 15_000 })
  })

  test('paginates the product picker and selects all matching search results', async ({ page }) => {
    const creds = await login(page)
    const productPrefix = `${FIXTURE_CATALOG_PICKER_PRODUCT_PREFIX} ${Date.now()}`
    const seededProductIds = await seedCatalogPickerProducts(
      page,
      creds.store_id,
      productPrefix,
      creds.accessToken,
    )

    try {
      await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)

      const name = `E2E Catalog Picker ${Date.now()}`
      await createCatalog(page, name)

      await page.getByRole('button', { name: /add products/i }).click()
      const picker = page.getByRole('dialog')
      await expect(picker.getByRole('heading', { name: /add products to catalog/i })).toBeVisible()

      await picker.getByRole('searchbox').fill(productPrefix)

      const productButtons = picker.getByRole('button', {
        name: new RegExp(productPrefix, 'i'),
      })
      await expect(productButtons.first()).toBeVisible({ timeout: 15_000 })
      await expect(productButtons).toHaveCount(25, { timeout: 15_000 })

      await picker.getByRole('button', { name: /load more/i }).click()
      await expect(productButtons).toHaveCount(FIXTURE_CATALOG_PICKER_PRODUCT_COUNT, {
        timeout: 15_000,
      })

      await picker
        .getByRole('button', {
          name: new RegExp(`select all ${FIXTURE_CATALOG_PICKER_PRODUCT_COUNT} matches`, 'i'),
        })
        .click()
      await picker
        .getByRole('button', {
          name: new RegExp(`^add ${FIXTURE_CATALOG_PICKER_PRODUCT_COUNT}$`, 'i'),
        })
        .click()
      await expect(picker).toBeHidden({ timeout: 15_000 })

      await expect(page.getByText(/^new$/i)).toHaveCount(FIXTURE_CATALOG_PICKER_PRODUCT_COUNT, {
        timeout: 15_000,
      })
    } finally {
      await deleteCatalogPickerProducts(page, creds.store_id, creds.accessToken, seededProductIds)
    }
  })

  // Agents write catalogs through the Admin API, where a price list id once
  // answered ok and saved nothing. The dashboard always sends the list inline,
  // so this path is only reachable through the API.
  test('refuses an existing price list given by id', async ({ page }) => {
    const creds = await login(page)
    const headers = {
      'X-Spree-Store-Id': creds.store_id,
      Authorization: `Bearer ${creds.accessToken}`,
    }
    const stamp = Date.now()

    const listResponse = await page.request.post('/api/v3/admin/price_lists', {
      headers,
      data: { name: `E2E Trade ${stamp}` },
    })
    expect(listResponse.ok()).toBe(true)
    const priceList = (await listResponse.json()) as { id: string }

    const name = `E2E Linked Catalog ${stamp}`
    const refusedCreate = await page.request.post('/api/v3/admin/catalogs', {
      headers,
      data: { name, price_list: priceList.id },
    })
    expect(refusedCreate.status()).toBe(422)
    const createError = (await refusedCreate.json()) as { error: { message: string } }
    expect(createError.error.message).toMatch(/cannot use an existing price list/i)

    const catalogResponse = await page.request.post('/api/v3/admin/catalogs', {
      headers,
      data: { name: `E2E Unpriced Catalog ${stamp}` },
    })
    expect(catalogResponse.ok()).toBe(true)
    const catalog = (await catalogResponse.json()) as { id: string }

    const refusedUpdate = await page.request.patch(`/api/v3/admin/catalogs/${catalog.id}`, {
      headers,
      data: { price_list: priceList.id },
    })
    expect(refusedUpdate.status()).toBe(422)

    const reread = await page.request.get(
      `/api/v3/admin/catalogs/${catalog.id}?expand=price_list`,
      {
        headers,
      },
    )
    const stored = (await reread.json()) as { price_list: unknown; pricing_strategy: string }
    expect(stored.price_list ?? null).toBeNull()
    expect(stored.pricing_strategy).toBe('base')

    // The refused create left nothing behind for the merchant to find.
    await gotoIndex(page, CATALOGS_PATH(creds.store_id), CTA)
    await expect(page.getByText(name)).toHaveCount(0)
  })
})
