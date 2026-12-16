import { expect, type Page, test } from '@playwright/test'
import {
  adminApiSession,
  adminRequest,
  deleteSeededRecords,
  FIXTURE_PROMO_PRODUCT,
  gotoIndex,
  login,
  openRowMenu,
  seedRecord,
} from './helpers'

const CATEGORIES_PATH = (storeId: string) => `/${storeId}/products/categories`
const CTA = /new category/i

// The category tree renders each row's name as a clickable <button> (it
// navigates to the detail page). Anchor on the exact name to avoid matching
// substrings of sibling categories created by other tests in the serial run.
function treeRow(page: Page, name: string) {
  return page.getByRole('button', { name: new RegExp(`^${name}$`) })
}

// Create a top-level category through the full-page "New category" form and
// land back on the tree. Returns once the new row is visible.
async function createCategory(page: Page, name: string) {
  await page.getByRole('button', { name: CTA }).click()
  await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })

  await page.locator('#category-name').fill(name)
  await page.getByRole('button', { name: /^save$/i }).click()

  // The name input already holds this value on the new form, so it cannot
  // prove save finished. Wait for create to replace `/new` with the edit
  // route; only then does Back land on the tree instead of racing the
  // replace onto the detail URL.
  await expect(page).toHaveURL(/\/products\/categories\/(?!new(?:\?|$))/, { timeout: 15_000 })
  await expect(page.locator('#category-name')).toHaveValue(name, { timeout: 15_000 })
  await page.getByRole('button', { name: /^back$/i }).click()
  await expect(page).toHaveURL(/\/products\/categories(?:\?|$)/, { timeout: 15_000 })
  // List page title is a CardTitle (not a heading role); the CTA proves we're on the tree.
  await expect(page.getByRole('button', { name: CTA })).toBeVisible({ timeout: 15_000 })
  await expect(page.getByRole('heading', { name: CTA })).toHaveCount(0)
  await expect(treeRow(page, name)).toBeVisible({ timeout: 15_000 })
}

// Unchecks the first channel the open category is published on, saves, and
// proves the choice survives a reload.
async function uncheckFirstPublishedChannel(page: Page) {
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
}

test.describe('categories management', () => {
  test('creates a category', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    const name = `E2E Category ${Date.now()}`
    await createCategory(page, name)

    await expect(treeRow(page, name)).toBeVisible()
  })

  test('shows the empty state when a search matches nothing', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    await page.getByPlaceholder(/search categories/i).fill(`no-match-${Date.now()}`)

    await expect(page.getByText('No categories match your search.')).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('Try adjusting your search or filters')).toBeVisible()
  })

  test('publishes on every active channel and keeps an unchecked one off', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })
    const name = `E2E Category Publishing ${Date.now()}`
    await page.locator('#category-name').fill(name)

    // A new category starts on every active channel, as the server would.
    await expect(page.getByText(/visible to customers now/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/categories\/(?!new(?:\?|$))/, { timeout: 15_000 })
    await expect(page.locator('#category-name')).toHaveValue(name, { timeout: 15_000 })
    const categoryId = page.url().match(/categories\/(ctg_[^/?]+)/)?.[1]

    try {
      await uncheckFirstPublishedChannel(page)
    } finally {
      // A leftover top-level row lengthens the tree the reposition test drags in.
      if (categoryId)
        await adminRequest(page, await adminApiSession(page), 'delete', `/categories/${categoryId}`)
    }
  })

  // Filled by the probes in src/testing/slot-probes.tsx.
  test('renders the plugin slots on the create and edit pages', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByText('Slot probe: category.form_main (new)')).toBeVisible()
    await expect(page.getByText('Slot probe: category.form_sidebar (new)')).toBeVisible()

    await page.locator('#category-name').fill(`E2E Slots ${Date.now()}`)
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText('Slot probe: category.form_main (edit)')).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('Slot probe: category.form_sidebar (edit)')).toBeVisible()
  })

  test('edits a category name', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    const original = `E2E Edit ${Date.now()}`
    await createCategory(page, original)

    // Click the category name in the tree → full-page edit.
    await treeRow(page, original).click()
    await expect(page.locator('#category-name')).toHaveValue(original, { timeout: 15_000 })

    const renamed = `${original} Renamed`
    await page.locator('#category-name').fill(renamed)
    // Navigating away while the save is in flight aborts it, so wait for it.
    const saved = page.waitForResponse(
      (response) =>
        response.request().method() === 'PATCH' &&
        /\/api\/v3\/admin\/categories\//.test(response.url()),
    )
    await page.getByRole('button', { name: /^save$/i }).click()
    expect((await saved).ok()).toBeTruthy()

    // Back to the tree — the renamed row is present, the old name is gone.
    await page.goto(CATEGORIES_PATH(creds.store_id))
    await expect(treeRow(page, renamed)).toBeVisible({ timeout: 15_000 })
    await expect(treeRow(page, original)).toHaveCount(0)
  })

  test('adds and removes a product', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    const name = `E2E Products ${Date.now()}`
    await createCategory(page, name)
    await treeRow(page, name).click()
    await expect(page.locator('#category-name')).toHaveValue(name, { timeout: 15_000 })

    // Fresh category: the products panel shows its empty state.
    await expect(page.getByText(/no products in this category yet/i)).toBeVisible({
      timeout: 15_000,
    })

    // Open the picker sheet, search for the seeded product, select it, confirm.
    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await expect(picker.getByRole('heading', { name: /add products to category/i })).toBeVisible()

    // Search is debounced + async; wait for the matching option to render
    // before selecting it.
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()

    // Selecting stages it; the confirm button flips from "Add 0" to "Add 1".
    const confirm = picker.getByRole('button', { name: /^add 1$/i })
    await expect(confirm).toBeEnabled({ timeout: 15_000 })
    await confirm.click()

    // The product row renders immediately, staged — the badge marks it as
    // not yet persisted, and the page's Save is what writes it.
    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await expect(productRow).toBeVisible({ timeout: 15_000 })
    await expect(productRow.getByText(/^new$/i)).toBeVisible()

    await page.getByRole('button', { name: /^save$/i }).click()

    // One Save, one toast — the membership flush rides inside the category
    // update and must not announce itself separately. Asserted before the
    // staged badge clears, because toasts auto-dismiss after a few seconds.
    // `[data-type]` is the toast root; dnd-kit also renders an empty
    // `role="status"` region, so counting that role would overcount.
    // Exactly one toast for the whole Save: the membership flush rides inside
    // the category update and must not announce itself separately.
    // `toHaveText` on the collection asserts the full stack in one shot, so a
    // second toast fails the array comparison rather than slipping past a
    // count that was momentarily 1.
    const toasts = page.locator('[role="status"][data-type]')
    await expect(toasts).toHaveText([/category updated/i])

    await expect(productRow.getByText(/^new$/i)).toHaveCount(0, { timeout: 15_000 })

    // Reload and prove the membership actually persisted.
    await page.reload()
    await expect(productRow).toBeVisible({ timeout: 15_000 })

    // Removing stages too — no confirm, because Save is the confirmation.
    await productRow.getByRole('button', { name: /remove from category/i }).click()
    await expect(productRow.getByRole('button', { name: /restore/i })).toBeVisible()

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/no products in this category yet/i)).toBeVisible({
      timeout: 15_000,
    })

    await page.reload()
    await expect(page.getByText(/no products in this category yet/i)).toBeVisible({
      timeout: 15_000,
    })
  })

  test('adds products while creating a category', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByRole('heading', { name: CTA })).toBeVisible({ timeout: 15_000 })
    await page.locator('#category-name').fill(`E2E New With Products ${Date.now()}`)

    await page.getByRole('button', { name: /add products/i }).click()
    const picker = page.getByRole('dialog')
    await picker.getByRole('searchbox').fill(FIXTURE_PROMO_PRODUCT)
    const option = picker
      .getByRole('button', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
      .first()
    await expect(option).toBeVisible({ timeout: 15_000 })
    await option.click()
    await picker.getByRole('button', { name: /^add 1$/i }).click()

    // Staged on the new form until the category exists.
    const productRow = page.getByRole('row', { name: new RegExp(FIXTURE_PROMO_PRODUCT, 'i') })
    await expect(productRow.getByText(/^new$/i)).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/categories\/(?!new(?:\?|$))/, { timeout: 15_000 })

    // The edit page reads the membership back from the server: persisted, not staged.
    await page.reload()
    await expect(productRow).toBeVisible({ timeout: 15_000 })
    await expect(productRow.getByText(/^new$/i)).toHaveCount(0)
  })

  test('repositions a top-level category', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, CATEGORIES_PATH(creds.store_id), CTA)

    // Two fresh siblings with a shared prefix so their relative order is
    // unambiguous and isolated from other rows.
    const prefix = `E2E Reorder ${Date.now()}`
    const first = `${prefix} A`
    const second = `${prefix} B`
    await createCategory(page, first)
    await createCategory(page, second)

    const rowA = treeRow(page, first)
    const rowB = treeRow(page, second)
    await expect(rowA).toBeVisible()
    await expect(rowB).toBeVisible()

    // Rows near the viewport's edge scroll the page as the pointer nears it,
    // dropping B onto A instead of above it, so the pair is centred first.
    await rowA.evaluate((element) => element.scrollIntoView({ block: 'center' }))

    // Drag B above A. dnd-kit's PointerSensor has `activationConstraint:
    // { distance: 5 }`, so move past the threshold before settling on the
    // target — a single dragTo() can land below the activation distance.
    const handleB = rowB.locator('xpath=ancestor::tr').getByLabel(/drag to reorder/i)
    const targetBox = await rowA.locator('xpath=ancestor::tr').boundingBox()
    if (!targetBox) throw new Error('could not resolve row A bounding box')

    await handleB.hover()
    await page.mouse.down()
    await page.mouse.move(targetBox.x + targetBox.width / 2, targetBox.y - 4, { steps: 8 })
    await page.mouse.move(targetBox.x + targetBox.width / 2, targetBox.y + 2, { steps: 4 })
    await page.mouse.up()

    // After reordering, B precedes A in the tree's DOM order. Compare the
    // vertical position of the two rows.
    await expect(async () => {
      const boxA = await rowA.boundingBox()
      const boxB = await rowB.boundingBox()
      expect(boxA && boxB).toBeTruthy()
      expect((boxB as { y: number }).y).toBeLessThan((boxA as { y: number }).y)
    }).toPass({ timeout: 15_000 })
  })
})

test.describe('category deletion', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  test('asks in the app before deleting a category', async ({ page }) => {
    const session = await login(page)
    const name = `E2E Delete Category ${Date.now()}`
    await seedRecord(page, session, '/categories', { name })
    await gotoIndex(page, CATEGORIES_PATH(session.store_id), CTA)
    await expect(treeRow(page, name)).toBeVisible({ timeout: 15_000 })

    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('heading', { name: /^delete category$/i })).toBeVisible()
    await expect(
      dialog.getByText(`Delete the category "${name}" and all its subcategories?`),
    ).toBeVisible()
    await dialog.getByRole('button', { name: /^delete$/i }).click()

    await expect(treeRow(page, name)).toHaveCount(0, { timeout: 15_000 })
  })
})

test.describe('category under an unpublished parent', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  test('reads as hidden on the channel and links to the parent', async ({ page }) => {
    const session = await login(page)
    const stamp = Date.now()
    const parentName = `E2E Hidden Parent ${stamp}`
    const parent = await seedRecord(page, session, '/categories', { name: parentName })
    const child = await adminRequest<{ id: string }>(page, session, 'post', '/categories', {
      name: `E2E Hidden Child ${stamp}`,
      parent_id: parent.id,
    })
    // Both start on every active channel; taking the parent off hides the child.
    await adminRequest(page, session, 'patch', `/categories/${parent.id}`, { publications: [] })

    await page.goto(`${CATEGORIES_PATH(session.store_id)}/${child.id}`)

    await expect(
      page.getByText(/a parent category is not published on this channel/i).first(),
    ).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/visible to customers now/i)).toHaveCount(0)

    await page
      .getByRole('link', { name: /^view parent category$/i })
      .first()
      .click()
    await expect(page.locator('#category-name')).toHaveValue(parentName, { timeout: 15_000 })
  })
})

test.describe('category tree past one page', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  // The Admin API returns at most 100 categories per page. The child is
  // created first and the parent after more than 100 others, then the child is
  // moved under it, so by id they land on different pages.
  test('nests a child under a parent that loads on a later page', async ({ page }) => {
    test.setTimeout(180_000)
    const session = await login(page)
    const stamp = Date.now()
    const childName = `E2E Paged Child ${stamp}`
    const parentName = `E2E Paged Parent ${stamp}`

    const child = await seedRecord(page, session, '/categories', { name: childName })
    // Deleting the filler root removes its children with it.
    const fillerRoot = await seedRecord(page, session, '/categories', {
      name: `E2E Paged Filler ${stamp}`,
    })
    for (let index = 0; index < 100; index += 1) {
      await adminRequest(page, session, 'post', '/categories', {
        name: `E2E Paged Filler ${stamp} ${index}`,
        parent_id: fillerRoot.id,
      })
    }
    const parent = await seedRecord(page, session, '/categories', { name: parentName })
    await adminRequest(page, session, 'patch', `/categories/${child.id}/reposition`, {
      new_parent_id: parent.id,
      new_position: 0,
    })

    await gotoIndex(page, CATEGORIES_PATH(session.store_id), CTA)

    // The parent shows collapsed with its child hidden, not the child at the top level.
    const parentRow = page.getByRole('row').filter({ has: treeRow(page, parentName) })
    await expect(parentRow).toBeVisible({ timeout: 15_000 })
    await expect(treeRow(page, childName)).toHaveCount(0)

    await parentRow.getByRole('button', { name: /^expand$/i }).click()
    await expect(treeRow(page, childName)).toBeVisible()

    const parentBox = await treeRow(page, parentName).boundingBox()
    const childBox = await treeRow(page, childName).boundingBox()
    expect(childBox?.x ?? 0).toBeGreaterThan(parentBox?.x ?? 0)
  })
})
