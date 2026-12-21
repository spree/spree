import { expect, test } from '@playwright/test'
import { gotoIndex, login } from './helpers'
import { createProduct } from './products-helpers'

const TRANSLATIONS_PATH = (storeId: string) => `/${storeId}/products/translations`

/** The records search — not the header "Search settings" command box. */
function coverageSearch(page: import('@playwright/test').Page) {
  return page.getByRole('searchbox', { name: 'Search…' })
}

async function seedProductWithPlainDescriptionTranslation(
  page: import('@playwright/test').Page,
  storeId: string,
  accessToken: string,
  name: string,
  descriptionDe: string,
): Promise<string> {
  const headers = {
    'X-Spree-Store-Id': storeId,
    Authorization: `Bearer ${accessToken}`,
  }
  const created = await page.request.post('/api/v3/admin/products', {
    headers,
    data: { name, status: 'active', price: '9.99' },
  })
  if (!created.ok()) {
    throw new Error(`Failed to seed product: ${created.status()} ${await created.text()}`)
  }
  const { id } = (await created.json()) as { id: string }

  const batched = await page.request.post('/api/v3/admin/translations/batch', {
    headers,
    data: {
      translations: [
        {
          resource_type: 'product',
          resource_id: id,
          values: { de: { description: descriptionDe } },
        },
      ],
    },
  })
  if (!batched.ok()) {
    throw new Error(`Failed to seed translation: ${batched.status()} ${await batched.text()}`)
  }

  return id
}

// The e2e store has a US/USD (default_locale en) market plus a Europe/EUR
// (default_locale de) market (see global-setup), so `de` is available as a
// non-default translation locale and the translations editor renders.
test.describe('product translations', () => {
  test('translates a product name into a non-default locale', async ({ page }) => {
    const creds = await login(page)

    const suffix = Date.now()
    const name = `E2E Translatable ${suffix}`
    await createProduct(page, creds.store_id, name)

    // Open the full-page translations editor from the launcher card.
    await page.getByRole('button', { name: /manage translations/i }).click()

    // The editor shows the Field | Original | <locale> spreadsheet. The
    // Original column shows the source value read-only.
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })
    await expect(dialog.getByTestId('source-name')).toContainText(name)

    // Grid cell for the `name` field in the `de` locale column.
    const translated = `Übersetzt ${suffix}`
    await dialog.getByLabel('name de').fill(translated)
    await dialog.getByRole('button', { name: /^save translations$/i }).click()

    // Success toast confirms persistence (UI-only assertion).
    await expect(page.getByText(/translations saved/i)).toBeVisible({ timeout: 15_000 })

    // Reopen the editor and confirm the translated value persisted.
    await page.getByRole('button', { name: /^close$/i }).click()
    await page.getByRole('button', { name: /manage translations/i }).click()
    await expect(page.getByRole('dialog').getByLabel('name de')).toHaveValue(translated, {
      timeout: 15_000,
    })
  })

  // An edit typed while a save is in flight could race the request (typed
  // back to the stored value, it would drop the pending edit while the server
  // still stored the earlier one), so the cells stay locked until it settles,
  // after a failure as after a success, and a failed save keeps the edit.
  test('locks the cells while a save is in flight', async ({ page }) => {
    const creds = await login(page)
    await createProduct(page, creds.store_id, `E2E Pending Save ${Date.now()}`)

    await page.getByRole('button', { name: /manage translations/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })
    const nameCell = dialog.getByLabel('name de')
    const richCell = dialog.getByLabel('description de', { exact: true })
    const save = dialog.getByRole('button', { name: /^save translations$/i })

    // Hold the batch until the test releases it: the first attempt fails, the
    // second goes through. Each attempt's gate exists before the click, so a
    // release that runs before the route handler is not lost.
    const gates = (['fail', 'pass'] as const).map((outcome) => {
      let open = () => {}
      const opened = new Promise<void>((resolve) => {
        open = resolve
      })
      return { outcome, opened, open }
    })
    const release = (outcome: 'fail' | 'pass') => {
      gates.find((gate) => gate.outcome === outcome)?.open()
    }
    let attempt = 0
    await page.route('**/api/v3/admin/translations/batch', async (route) => {
      const gate = gates[attempt++] ?? gates[gates.length - 1]
      await gate.opened
      if (gate.outcome === 'fail') {
        await route.fulfill({
          status: 422,
          contentType: 'application/json',
          body: JSON.stringify({ error: { code: 'validation_error', message: 'Held for E2E' } }),
        })
      } else await route.continue()
    })

    await nameCell.fill('Erster Versuch')
    await save.click()
    await expect(nameCell).toBeDisabled()
    await expect(richCell).toHaveAttribute('contenteditable', 'false')
    // The rich-text toolbar is out of reach too, keyboard included: Undo would
    // otherwise still change the cell.
    const toolbar = dialog
      .locator('[data-slot="rich-text-editor"]')
      .filter({ has: page.getByLabel('description de', { exact: true }) })
      .locator('[data-slot="rich-text-editor-toolbar"]')
    await expect(toolbar).toHaveAttribute('inert', '')

    release('fail')
    await expect(page.getByText(/held for e2e|could not save translations/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(nameCell).toBeEnabled()
    await expect(richCell).toHaveAttribute('contenteditable', 'true')
    await expect(toolbar).not.toHaveAttribute('inert')
    // The failed save leaves the edit pending.
    await expect(nameCell).toHaveValue('Erster Versuch')
    await expect(save).toBeEnabled()

    await save.click()
    await expect(nameCell).toBeDisabled()
    release('pass')
    await expect(page.getByText(/translations saved/i)).toBeVisible({ timeout: 15_000 })
    await expect(nameCell).toBeEnabled()
    await expect(nameCell).toHaveValue('Erster Versuch')
    await expect(save).toBeDisabled()
  })

  test('focusing a rich-text cell without typing does not mark the editor dirty', async ({
    page,
  }) => {
    const creds = await login(page)
    await createProduct(page, creds.store_id, `E2E RichText ${Date.now()}`)

    await page.getByRole('button', { name: /manage translations/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })

    // Save is disabled while nothing is dirty.
    const save = dialog.getByRole('button', { name: /^save translations$/i })
    await expect(save).toBeDisabled()

    // Click into the description (rich-text) cell — its editor emits `<p></p>`
    // on mount/focus, which must NOT register as a change. Exact match so it
    // doesn't also resolve `meta_description de`.
    await dialog.getByLabel('description de', { exact: true }).click()

    await expect(save).toBeDisabled()
    await expect(dialog.getByText(/unsaved change/i)).toHaveCount(0)
  })

  test('opening a record whose description is stored as plain text is not dirty', async ({
    page,
  }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const name = `E2E PlainDesc ${suffix}`
    // Sample-data / CSV translations store description as bare text. TipTap
    // wraps that in `<p>` on mount — that wrap must not count as an edit.
    await seedProductWithPlainDescriptionTranslation(
      page,
      creds.store_id,
      creds.accessToken,
      name,
      'Höhenverstellbarer Standventilator mit 40cm Rotordurchmesser',
    )

    await gotoIndex(page, TRANSLATIONS_PATH(creds.store_id), /^import$/i)
    await coverageSearch(page).fill(name)
    await page.getByRole('button', { name }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })
    await expect(dialog.getByRole('button', { name: /^save translations$/i })).toBeDisabled()
    await expect(dialog.getByText(/unsaved change/i)).toHaveCount(0)
  })

  // The Original column shows a rich-text description as formatted text, the
  // way the editor beside it shows the translation, and never runs its script.
  test('shows a rich-text original as formatted paragraphs', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const name = `E2E RichOriginal ${suffix}`
    const created = await page.request.post('/api/v3/admin/products', {
      headers: { 'X-Spree-Store-Id': creds.store_id, Authorization: `Bearer ${creds.accessToken}` },
      data: {
        name,
        status: 'active',
        price: '9.99',
        description:
          '<p>First paragraph</p><p>Second <strong>bold</strong> paragraph</p><img src="x" onerror="window.__xss = true">',
      },
    })
    expect(created.ok()).toBeTruthy()

    await gotoIndex(page, TRANSLATIONS_PATH(creds.store_id), /^import$/i)
    await coverageSearch(page).fill(name)
    await page.getByRole('button', { name }).click()

    const dialog = page.getByRole('dialog')
    const original = dialog.getByTestId('source-description')
    await expect(original.locator('p')).toHaveText(['First paragraph', 'Second bold paragraph'], {
      timeout: 15_000,
    })
    await expect(original.locator('strong')).toHaveText('bold')
    await expect(original.locator('img')).not.toHaveAttribute('onerror')
    expect(await page.evaluate(() => (window as { __xss?: boolean }).__xss)).toBeUndefined()
  })

  test('renaming a product refreshes the translations coverage list', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const name = `E2E Rename ${suffix}`
    const renamed = `E2E Renamed ${suffix}`
    await createProduct(page, creds.store_id, name)
    const productUrl = page.url()

    await gotoIndex(page, TRANSLATIONS_PATH(creds.store_id), /^import$/i)
    await coverageSearch(page).fill(name)
    await expect(page.getByRole('row', { name: new RegExp(name) })).toBeVisible({ timeout: 15_000 })

    await page.goto(productUrl)
    await expect(page.getByLabel(/^name$/i)).toHaveValue(name, { timeout: 15_000 })
    await page.getByLabel(/^name$/i).fill(renamed)
    await page.getByRole('button', { name: /^save product$/i }).click()
    await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 15_000 })

    await gotoIndex(page, TRANSLATIONS_PATH(creds.store_id), /^import$/i)
    await coverageSearch(page).fill(renamed)
    await expect(page.getByRole('row', { name: new RegExp(renamed) })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('saving a translation refreshes the coverage grid behind the editor', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const name = `E2E Coverage ${suffix}`
    await createProduct(page, creds.store_id, name)

    await gotoIndex(page, TRANSLATIONS_PATH(creds.store_id), /^import$/i)
    await coverageSearch(page).fill(name)
    const row = page.getByRole('row', { name: new RegExp(name) })
    await expect(row).toBeVisible({ timeout: 15_000 })
    // Other specs may add languages to the shared store, so read the German
    // column rather than the whole row.
    const headers = page.getByRole('table').filter({ has: row }).getByRole('columnheader')
    const germanColumn = (await headers.allInnerTexts()).findIndex((text) => text.trim() === 'de')
    expect(germanColumn).toBeGreaterThan(-1)
    const germanCell = row.getByRole('cell').nth(germanColumn)
    await expect(germanCell.getByText('—')).toBeVisible()

    await row.getByRole('button', { name }).click()
    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })

    await dialog.getByLabel('name de').fill(`Übersetzt ${suffix}`)
    await dialog.getByRole('button', { name: /^save translations$/i }).click()
    await expect(page.getByText(/translations saved/i)).toBeVisible({ timeout: 15_000 })
    await dialog.getByRole('button', { name: /^close$/i }).click()

    await expect(germanCell.getByText('—')).toBeHidden({ timeout: 15_000 })
    await expect(germanCell.getByText(/\d+\/\d+/)).toBeVisible()
  })
})
