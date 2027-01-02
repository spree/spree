import { readFileSync } from 'node:fs'
import * as path from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, type Page, test } from '@playwright/test'
import {
  adminApiSession,
  adminRequest,
  clickBulkAction,
  deleteSeededRecords,
  FIXTURE_LEDGER_ENGRAVED_PRODUCT,
  FIXTURE_SELLER_USER_EMAIL,
  FIXTURE_SELLER_WRITER_EMAIL,
  login,
  openRowMenu,
  seedRecord,
  sellerLogin,
  withSellerOptionAdditions,
} from './helpers'
import {
  addOptionToVariants,
  categorizationCard,
  inventoryCard,
  mediaCard,
  variantsCard,
} from './products-helpers'

// The card serves whatever is attached, so the shared image fixture will do.
const DIGITAL_FILE = path.join(
  path.dirname(fileURLToPath(import.meta.url)),
  'fixtures/test-image.png',
)

/** Lists a product from the panel's form and returns to the seller's product list. */
async function listProduct(page: Page, home: string, name: string) {
  await page.goto(`${home}/products/new`)
  await page.locator('#product-name').fill(name)
  await page.getByRole('button', { name: /^save$/i }).click()
  await expect(page).toHaveURL(/\/products\/prod_/, { timeout: 20_000 })
  await expect(page.getByRole('heading', { name })).toBeVisible()
}

/**
 * An option type the marketplace defines, with two values, through the Admin
 * API. Seeded so `afterEach` deletes it: the vocabulary is store-wide, and left
 * behind it would push later runs' option types past the form's one page.
 */
async function marketplaceOptionType(page: Page) {
  const suffix = Date.now()
  const label = `E2E Seller Size ${suffix}`
  const admin = await adminApiSession(page)
  const optionType = await seedRecord(page, admin, '/option_types', {
    name: `e2e-seller-size-${suffix}`,
    label,
    option_values: [
      { name: 'small', label: 'Small' },
      { name: 'large', label: 'Large' },
    ],
  })
  return { admin, id: optionType.id, label }
}

function productRow(page: Page, name: string) {
  return page.getByRole('row').filter({ hasText: name })
}

async function selectProduct(page: Page, name: string) {
  await productRow(page, name)
    .getByRole('checkbox', { name: /select row/i })
    .check()
}

test.describe('seller panel — products', () => {
  test.afterEach(async ({ page }) => {
    await deleteSeededRecords(page)
  })

  test('shows how many units of a listing are in stock', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    // A shelf of this test's own, so the product has somewhere to hold stock.
    const shelf = `E2E Shelf ${Date.now()}`
    try {
      await page.goto(`${home}/settings/stock-locations`)
      await page.getByRole('button', { name: /add stock location/i }).click({ timeout: 15_000 })
      await page.locator('#name').fill(shelf)
      await page.getByRole('button', { name: /create stock location/i }).click()
      await expect(page.getByRole('row').filter({ hasText: shelf })).toBeVisible({
        timeout: 15_000,
      })

      const name = `E2E Stocked Lamp ${Date.now()}`
      await listProduct(page, home, name)

      const onHand = inventoryCard(page).getByRole('textbox', {
        name: new RegExp(`^on hand at ${shelf}$`, 'i'),
      })
      await onHand.dblclick()
      await onHand.fill('7')
      await onHand.press('Tab')
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })

      await page.goto(`${home}/products`)
      await expect(productRow(page, name).getByText(/^7 in stock$/i)).toBeVisible({
        timeout: 15_000,
      })

      // This seller is not approved to sell yet, so none of its variants count
      // as purchasable; the operator's search still reads the units on hand.
      const operator = await login(page)
      await page.goto(`/${operator.store_id}`)
      await page.getByRole('button', { name: /^search\b/i }).click()
      await page.getByRole('dialog').getByRole('combobox').fill(name)
      await expect(
        page
          .getByRole('option')
          .filter({ hasText: name })
          .getByText(/^in stock$/i),
      ).toBeVisible({ timeout: 15_000 })
    } finally {
      // The fixture seller is shared, so its locations must not pile up.
      const admin = await adminApiSession(page)
      const found = await adminRequest<{ data: { id: string }[] }>(
        page,
        admin,
        'get',
        `/stock_locations?q[name_eq]=${encodeURIComponent(shelf)}`,
      )
      for (const location of found.data) {
        await adminRequest(page, admin, 'delete', `/stock_locations/${location.id}`)
      }
    }
  })

  test('renames a listing from its own page', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Vase ${Date.now()}`
    await listProduct(page, home, name)

    await page.locator('#product-name').fill(`${name} (large)`)
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })

    await page.goto(`${home}/products`)
    await expect(productRow(page, `${name} (large)`)).toBeVisible({ timeout: 15_000 })
  })

  // A save sends what was in the form when it started; anything typed while
  // it runs was not sent, so it stays as an unsaved change.
  test('keeps an edit typed while a save is in flight', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Jug ${Date.now()}`
    await listProduct(page, home, name)

    let releaseSave: () => void = () => {}
    const saveHeld = new Promise<void>((resolve) => {
      releaseSave = resolve
    })
    await page.route(/\/products\/prod_[^/?]+(\?.*)?$/, async (route) => {
      if (route.request().method() === 'PATCH') await saveHeld
      await route.continue()
    })
    try {
      const nameInput = page.locator('#product-name')
      await nameInput.fill(`${name} (small)`)
      const saveSent = page.waitForRequest(
        (request) => request.method() === 'PATCH' && /\/products\/prod_/.test(request.url()),
      )
      await page.getByRole('button', { name: /^save$/i }).click()
      await saveSent
      await nameInput.fill(`${name} (large)`)
      releaseSave()
      await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })

      await expect(page.getByRole('heading', { name: `${name} (small)` })).toBeVisible({
        timeout: 15_000,
      })
      await expect(nameInput).toHaveValue(`${name} (large)`)
      await expect(page.getByText(/unsaved changes/i).first()).toBeVisible()
    } finally {
      await page.unrouteAll({ behavior: 'ignoreErrors' })
    }
  })

  // A reorder is a programmatic change, not typing, and must survive too.
  test('keeps a media reorder made while a save is in flight', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Bowl ${Date.now()}`
    await listProduct(page, home, name)

    const media = mediaCard(page)
    const tiles = media.locator('[data-slot="media-thumbnail"]')
    // Two names for one image: each thumbnail's URL ends with its file name.
    const image = readFileSync(DIGITAL_FILE)
    await media.locator('input[type="file"]').setInputFiles([
      { name: 'first.png', mimeType: 'image/png', buffer: image },
      { name: 'second.png', mimeType: 'image/png', buffer: image },
    ])
    await expect(tiles).toHaveCount(2, { timeout: 15_000 })
    await expect(media.locator('.animate-spin')).toHaveCount(0, { timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })
    await page.reload()
    await expect(tiles).toHaveCount(2, { timeout: 30_000 })
    await expect(tiles.first().locator('img')).toHaveAttribute('src', /first\.png$/)

    let releaseSave: () => void = () => {}
    const saveHeld = new Promise<void>((resolve) => {
      releaseSave = resolve
    })
    await page.route(/\/products\/prod_[^/?]+(\?.*)?$/, async (route) => {
      if (route.request().method() === 'PATCH') await saveHeld
      await route.continue()
    })
    try {
      await page.locator('#product-name').fill(`${name} (deep)`)
      const saveSent = page.waitForRequest(
        (request) => request.method() === 'PATCH' && /\/products\/prod_/.test(request.url()),
      )
      await page.getByRole('button', { name: /^save$/i }).click()
      await saveSent

      // dnd-kit starts a drag only after the pointer moves 5px, so the move
      // is made in steps rather than one jump.
      const target = await tiles.nth(1).boundingBox()
      if (!target) throw new Error('could not resolve the second tile')
      await tiles.first().hover()
      await tiles
        .first()
        .getByLabel(/drag to reorder/i)
        .hover()
      await page.mouse.down()
      await page.mouse.move(target.x + target.width / 2, target.y + target.height / 2, {
        steps: 8,
      })
      await page.mouse.move(target.x + target.width / 2 + 4, target.y + target.height / 2, {
        steps: 4,
      })
      await page.mouse.up()
      await expect(tiles.first().locator('img')).toHaveAttribute('src', /second\.png$/)
      releaseSave()

      await expect(page.getByRole('heading', { name: `${name} (deep)` })).toBeVisible({
        timeout: 15_000,
      })
      await expect(tiles.first().locator('img')).toHaveAttribute('src', /second\.png$/)
      await expect(page.getByText(/unsaved changes/i).first()).toBeVisible()
    } finally {
      await page.unrouteAll({ behavior: 'ignoreErrors' })
    }
  })

  // Saving the product never removes a file it was not sent, so removal goes
  // through its own delete — and a later save must not try it again.
  test('removes a gallery image on save, and saves again cleanly', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Lamp ${Date.now()}`
    await listProduct(page, home, name)

    const media = mediaCard(page)
    const tiles = media.locator('[data-slot="media-thumbnail"]')
    await media.locator('input[type="file"]').setInputFiles(DIGITAL_FILE)
    await expect(tiles).toHaveCount(1, { timeout: 15_000 })
    await expect(media.locator('.animate-spin')).toHaveCount(0, { timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })
    await page.reload()
    await expect(tiles).toHaveCount(1, { timeout: 30_000 })

    await tiles.first().hover()
    await tiles.first().getByRole('checkbox').check()
    await media.getByRole('button', { name: /^remove$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^remove$/i })
      .click()
    await expect(tiles).toHaveCount(0)
    // The file is deleted after the product saves, so the confirmation can
    // show before the delete lands; reloading then would cut it off.
    const removed = page.waitForResponse(
      (response) => response.request().method() === 'DELETE' && response.url().includes('/media/'),
    )
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 15_000 })
    expect((await removed).ok()).toBe(true)

    await page.reload()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 30_000 })
    await expect(tiles).toHaveCount(0)

    await page.locator('#product-name').fill(`${name} (desk)`)
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('heading', { name: `${name} (desk)` })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/something went wrong/i)).toHaveCount(0)
  })

  // The option types are the marketplace's; the variants built from them are
  // the seller's.
  test("builds variants from the marketplace's option types", async ({ page }) => {
    const { admin, label } = await marketplaceOptionType(page)
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Sized Lamp ${Date.now()}`

    await page.goto(`${home}/products/new`)
    await page.locator('#product-name').fill(name)
    await addOptionToVariants(page, label, ['Small', 'Large'])

    const skuInputs = variantsCard(page).getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/prod_/, { timeout: 20_000 })
    const productId = page.url().match(/\/products\/(prod_[^/?#]+)/)?.[1]
    try {
      await page.reload()
      await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 30_000 })
      await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })
      await expect(variantsCard(page).getByText(label).first()).toBeVisible()
    } finally {
      // Before `afterEach` deletes the option type, which its variants use.
      if (productId) {
        await adminRequest(page, admin, 'delete', `/products/${productId}`).catch(() => undefined)
      }
    }
  })

  // Discard goes back to what was last saved, not to the page as first loaded.
  test('discards back to the saved variants after a save', async ({ page }) => {
    const { admin, label } = await marketplaceOptionType(page)
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Trimmed Lamp ${Date.now()}`

    await page.goto(`${home}/products/new`)
    await page.locator('#product-name').fill(name)
    await addOptionToVariants(page, label, ['Small', 'Large'])
    const card = variantsCard(page)
    const skuInputs = card.getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/prod_/, { timeout: 20_000 })
    const productId = page.url().match(/\/products\/(prod_[^/?#]+)/)?.[1]
    try {
      await page.reload()
      await expect(skuInputs).toHaveCount(2, { timeout: 30_000 })

      await card.getByRole('button', { name: /^remove .*\blarge$/i }).click()
      await expect(skuInputs).toHaveCount(1)
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 15_000 })

      await page.locator('#product-name').fill(`${name} (desk)`)
      await page.getByRole('button', { name: /^discard$/i }).click()
      await expect(page.locator('#product-name')).toHaveValue(name)
      await expect(skuInputs).toHaveCount(1)
      await expect(card.getByRole('button', { name: /^remove .*\blarge$/i })).toHaveCount(0)
    } finally {
      if (productId) {
        await adminRequest(page, admin, 'delete', `/products/${productId}`).catch(() => undefined)
      }
    }
  })

  // A refetch while a save is in flight (here, from a status change) must not
  // free the Variants card's Keep all before the save decides what it deletes.
  test('holds Keep all while a save is in flight, even across a refetch', async ({ page }) => {
    const { admin, label } = await marketplaceOptionType(page)
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Held Lamp ${Date.now()}`

    await page.goto(`${home}/products/new`)
    await page.locator('#product-name').fill(name)
    await addOptionToVariants(page, label, ['Small', 'Large'])
    const card = variantsCard(page)
    const skuInputs = card.getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/prod_/, { timeout: 20_000 })
    const productId = page.url().match(/\/products\/(prod_[^/?#]+)/)?.[1]
    try {
      await page.reload()
      await expect(skuInputs).toHaveCount(2, { timeout: 30_000 })

      // Deselect Large, so the banner offers to keep it.
      await card.getByRole('button', { name: 'Edit', exact: true }).first().click()
      await card.getByRole('button', { name: 'Large', exact: true }).click()
      await card.getByRole('button', { name: /^done$/i }).click()
      const keepAll = card.getByRole('button', { name: /^keep all$/i })
      await expect(keepAll).toBeEnabled()

      let releaseSave: () => void = () => {}
      const saveHeld = new Promise<void>((resolve) => {
        releaseSave = resolve
      })
      await page.route(/\/products\/prod_[^/?]+(\?.*)?$/, async (route) => {
        if (route.request().method() === 'PATCH') await saveHeld
        await route.continue()
      })

      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(keepAll).toBeDisabled()
      await page.getByRole('button', { name: /^submit for review$/i }).click()
      await expect(page.getByText(/^status updated$/i).last()).toBeVisible({ timeout: 15_000 })
      // The refetched product has landed once the page shows its new status.
      await expect(page.getByText(/^in review$/i).first()).toBeVisible({ timeout: 15_000 })
      await expect(keepAll).toBeDisabled()

      releaseSave()
      await expect(page.getByText(/^product saved$/i).last()).toBeVisible({ timeout: 30_000 })
      await expect(card.getByText(/no longer match/i)).toHaveCount(0)
    } finally {
      await page.unrouteAll({ behavior: 'ignoreErrors' })
      if (productId) {
        await adminRequest(page, admin, 'delete', `/products/${productId}`).catch(() => undefined)
      }
    }
  })

  // By default the marketplace manages its options: a seller picks from them,
  // and the builder offers no way to add to them.
  test('offers no way to add an option type or value', async ({ page }) => {
    const { label } = await marketplaceOptionType(page)
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)

    await page.goto(`${home}/products/new`)
    const card = variantsCard(page)
    await card.getByRole('button', { name: /add option/i }).click()
    await expect(card.getByRole('button', { name: /new option type/i })).toHaveCount(0)
    await card.getByRole('combobox').first().click()
    await page.getByRole('option', { name: label, exact: true }).click()
    await expect(card.getByRole('button', { name: 'Small', exact: true })).toBeVisible()
    await expect(card.getByRole('button', { name: /new value/i })).toHaveCount(0)
  })

  // With `values`, a seller adds a value to the marketplace's option type,
  // and it is picked for the listing at once.
  test('adds a value to an option type when the marketplace allows it', async ({ page }) => {
    const { admin, id, label } = await marketplaceOptionType(page)
    const name = `E2E Linen Lamp ${Date.now()}`

    await withSellerOptionAdditions(page, 'values', async () => {
      const card = variantsCard(page)

      // The panel seller is not approved yet, so it adds nothing.
      const pendingHome = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
      await page.goto(`${pendingHome}/products/new`)
      await card.getByRole('button', { name: /add option/i }).click()
      await card.getByRole('combobox').first().click()
      await page.getByRole('option', { name: label, exact: true }).click()
      await expect(card.getByRole('button', { name: 'Small', exact: true })).toBeVisible()
      await expect(card.getByRole('button', { name: /new value/i })).toHaveCount(0)

      // The ledger seller is approved, as a seller must be to add.
      const home = await sellerLogin(page, FIXTURE_SELLER_USER_EMAIL)
      await page.goto(`${home}/products/new`)
      await page.locator('#product-name').fill(name)

      await card.getByRole('button', { name: /add option/i }).click()
      await expect(card.getByRole('button', { name: /new option type/i })).toHaveCount(0)
      await card.getByRole('combobox').first().click()
      await page.getByRole('option', { name: label, exact: true }).click()
      await card.getByRole('button', { name: /new value/i }).click()
      await card.locator('#new-option-value-label').fill('Extra large')
      await card.getByRole('button', { name: /^create$/i }).click()

      await expect(card.getByRole('button', { name: 'Extra large', exact: true })).toHaveAttribute(
        'aria-pressed',
        'true',
      )
      await card.getByRole('button', { name: /^done$/i }).click()
      await expect(card.getByRole('textbox', { name: /^sku$/i })).toHaveCount(1, {
        timeout: 15_000,
      })
    })

    const optionType = await adminRequest<{
      option_values: { name: string; added_by_seller_id: string | null }[]
    }>(page, admin, 'get', `/option_types/${id}?expand=option_values`)
    const added = optionType.option_values.find((value) => value.name === 'extra-large')
    expect(added?.added_by_seller_id).toMatch(/^sel_/)
  })

  // With `types_and_values`, a seller adds an option type, which stays out of
  // the storefront filters until staff turn them on.
  test('adds an option type when the marketplace allows it', async ({ page }) => {
    const suffix = Date.now()
    const label = `E2E Seller Material ${suffix}`
    const admin = await adminApiSession(page)

    await withSellerOptionAdditions(page, 'types_and_values', async () => {
      // The ledger seller is approved, as a seller must be to add.
      const home = await sellerLogin(page, FIXTURE_SELLER_USER_EMAIL)
      await page.goto(`${home}/products/new`)

      const card = variantsCard(page)
      await card.getByRole('button', { name: /add option/i }).click()
      await card.getByRole('button', { name: /new option type/i }).click()
      await card.locator('#new-option-type-label').fill(label)
      await card.getByRole('button', { name: /^create$/i }).click()
      await card.getByRole('button', { name: /new value/i }).click()
      await card.locator('#new-option-value-label').fill('Linen')
      await card.getByRole('button', { name: /^create$/i }).click()
      await card.getByRole('button', { name: /^done$/i }).click()

      await expect(card.getByText(label).first()).toBeVisible()
      await expect(card.getByText('Linen', { exact: true }).first()).toBeVisible()
    })

    const { data } = await adminRequest<{
      data: { id: string; filterable: boolean; added_by_seller_id: string | null }[]
    }>(page, admin, 'get', `/option_types?q[name_eq]=e2e-seller-material-${suffix}`)
    expect(data).toHaveLength(1)
    expect(data[0].filterable).toBe(false)
    expect(data[0].added_by_seller_id).toMatch(/^sel_/)
    await adminRequest(page, admin, 'delete', `/option_types/${data[0].id}`)
  })

  // A product type is what hands a seller its option types, so picking one on
  // a new listing offers them in Variants, ready for values.
  test("offers a product type's option types on a new listing", async ({ page }) => {
    const { admin, id, label } = await marketplaceOptionType(page)
    const typeName = `E2E Seller Type ${Date.now()}`
    // Seeded after the option type, so it is deleted first.
    await seedRecord(page, admin, '/product_types', { name: typeName, option_type_ids: [id] })
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)

    await page.goto(`${home}/products/new`)
    await page.locator('#product-name').fill(`E2E Typed Lamp ${Date.now()}`)
    await categorizationCard(page).getByRole('combobox').first().click()
    await page.getByRole('option', { name: typeName, exact: true }).click()

    const card = variantsCard(page)
    await expect(card.getByText(label).first()).toBeVisible({ timeout: 15_000 })
    await card.getByRole('button', { name: 'Small', exact: true }).click()
    await card.getByRole('button', { name: 'Large', exact: true }).click()
    await card.getByRole('button', { name: /^done$/i }).click()
    await expect(card.getByRole('textbox', { name: /^sku$/i })).toHaveCount(2, {
      timeout: 15_000,
    })
  })

  // A distribution agreement is the seller's to honour, so they choose the
  // markets a listing is kept out of (docs/plans/6.1-product-market-availability.md).
  test('keeps a listing out of a market', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Kettle ${Date.now()}`
    await listProduct(page, home, name)

    await page.getByRole('combobox', { name: /^sold in$/i }).click()
    await page.getByRole('option', { name: /^all markets except/i }).click()
    await page.getByPlaceholder(/choose markets/i).fill('Europe')
    await page.getByRole('option', { name: /^europe$/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expect(page.getByRole('combobox', { name: /^sold in$/i })).toHaveText(
      /all markets except/i,
      { timeout: 15_000 },
    )
    await expect(page.locator('[data-slot="combobox-chip"]', { hasText: 'Europe' })).toBeVisible()
  })

  // Putting a product on sale is the marketplace's decision; the seller asks.
  test('submits a draft for review', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Bowl ${Date.now()}`
    await listProduct(page, home, name)

    await page.goto(`${home}/products`)
    await expect(productRow(page, name).getByText(/^draft$/i)).toBeVisible({ timeout: 15_000 })
    await selectProduct(page, name)
    await clickBulkAction(page, /submit for review/i)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /submit for review/i })
      .click()

    await expect(productRow(page, name).getByText(/^in review$/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  // Changing the status does not save the form, so unsaved edits come first.
  test('takes a listing down only once its edits are saved', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Teapot ${Date.now()}`
    await listProduct(page, home, name)
    await page.getByRole('button', { name: /^submit for review$/i }).click()
    await expect(page.getByText(/^in review$/i).first()).toBeVisible({ timeout: 15_000 })

    const renamed = `${name} (blue)`
    await page.locator('#product-name').fill(renamed)
    await page.getByRole('button', { name: /^take down$/i }).click()
    await expect(page.getByText(/save your changes first/i)).toBeVisible()
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await page.getByRole('button', { name: /^archive$/i }).click()
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await expect(page.getByText(/^in review$/i).first()).toBeVisible()

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/unsaved changes/i)).toHaveCount(0, { timeout: 15_000 })

    await page.getByRole('button', { name: /^take down$/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: `Take ${renamed} down?` })).toBeVisible()
    await dialog.getByRole('button', { name: /^take down$/i }).click()
    await expect(page.getByText(/^draft$/i).first()).toBeVisible({ timeout: 15_000 })
  })

  test('deletes a listing from its own page', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Row Menu Mug ${Date.now()}`
    await listProduct(page, home, name)

    await page.goto(`${home}/products`)
    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    await expect(page).toHaveURL(/\/products\/prod_/, { timeout: 15_000 })

    await page
      .getByRole('button', { name: /more actions|actions/i })
      .first()
      .click()
    await page.getByRole('menuitem', { name: /^delete product$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete product$/i })
      .click()
    await expect(page.getByRole('heading', { name: 'Products', level: 1 })).toBeVisible({
      timeout: 15_000,
    })
    await expect(productRow(page, name)).toHaveCount(0, { timeout: 15_000 })
  })

  test('says why a listing that has been sold cannot be deleted', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_USER_EMAIL)
    await page.goto(`${home}/products`)
    await openRowMenu(page, FIXTURE_LEDGER_ENGRAVED_PRODUCT)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(page.getByText(/cannot delete products/i)).toBeVisible({ timeout: 15_000 })
    await expect(productRow(page, FIXTURE_LEDGER_ENGRAVED_PRODUCT)).toBeVisible()
  })

  test('deletes a listing after confirming', async ({ page }) => {
    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const name = `E2E Chipped Mug ${Date.now()}`
    await listProduct(page, home, name)

    await page.goto(`${home}/products`)
    await expect(productRow(page, name)).toBeVisible({ timeout: 15_000 })
    await selectProduct(page, name)
    await clickBulkAction(page, /^delete$/i)
    await expect(
      page.getByRole('heading', { name: /delete the selected products\?/i }),
    ).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(productRow(page, name)).toHaveCount(0, { timeout: 15_000 })
  })

  // A seller selling downloads manages the files on their own listing.
  test('uploads a digital file, sets its download limits, replaces it, then removes it', async ({
    page,
  }) => {
    // Off by default: the marketplace opens file uploads to its sellers. The
    // replacement below is a format nothing recognises, which the default
    // type list refuses, so the marketplace admits unknown binaries too.
    const admin = await adminApiSession(page)
    const store = await adminRequest<{
      seller_digital_assets_enabled: boolean
      seller_digital_asset_content_types: string[]
    }>(page, admin, 'get', '/store')
    await adminRequest(page, admin, 'patch', '/store', {
      seller_digital_assets_enabled: true,
      seller_digital_asset_content_types: Array.from(
        new Set([...store.seller_digital_asset_content_types, 'application/octet-stream']),
      ),
    })

    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    await listProduct(page, home, `E2E Amp Model ${Date.now()}`)

    const digitalCard = page
      .locator('[data-slot="section"]')
      .filter({ has: page.locator('[data-slot="section-title"]', { hasText: /^Digital files$/ }) })
    await expect(digitalCard).toHaveCount(1)

    const fileName = path.basename(DIGITAL_FILE)
    const chooser = page.waitForEvent('filechooser')
    await digitalCard.getByRole('button', { name: /drag & drop files here/i }).click()
    await (await chooser).setFiles(DIGITAL_FILE)

    const fileRow = digitalCard.locator('tr').filter({ hasText: fileName })
    await expect(fileRow).toBeVisible({ timeout: 30_000 })

    await openRowMenu(page, fileName)
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    const sheet = page.getByRole('dialog')
    await sheet.getByLabel(/downloads allowed/i).fill('3')
    await sheet.getByLabel(/days available/i).fill('30')
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(sheet).toBeHidden()

    await expect(fileRow.getByRole('cell', { name: '3', exact: true })).toBeVisible({
      timeout: 15_000,
    })
    await expect(fileRow.getByRole('cell', { name: '30', exact: true })).toBeVisible()

    // Replacing keeps the row and its limits; only the file changes.
    const replacementName = 'clean-tube-amp.nam'
    await openRowMenu(page, fileName)
    await page.getByRole('menuitem', { name: /replace file/i }).click()
    const replaceChooser = page.waitForEvent('filechooser')
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^confirm$/i })
      .click()
    await (await replaceChooser).setFiles({
      name: replacementName,
      mimeType: 'application/octet-stream',
      buffer: Buffer.from('replacement capture'),
    })
    const replacedRow = digitalCard.locator('tr').filter({ hasText: replacementName })
    await expect(replacedRow).toBeVisible({ timeout: 30_000 })
    await expect(replacedRow.getByRole('cell', { name: '3', exact: true })).toBeVisible()

    await openRowMenu(page, replacementName)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^confirm$/i })
      .click()

    await expect(replacedRow).toBeHidden({ timeout: 15_000 })
    await expect(digitalCard.getByText(/drag & drop files here/i)).toBeVisible()

    // Put the store back so later specs read what the seed left.
    await adminRequest(page, admin, 'patch', '/store', {
      seller_digital_assets_enabled: store.seller_digital_assets_enabled,
      seller_digital_asset_content_types: store.seller_digital_asset_content_types,
    })
  })
})
