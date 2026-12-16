import { expect, type Page, test } from '@playwright/test'
import {
  csvFile,
  deleteSeededRecords,
  expandCustomFieldsCard,
  login,
  seedRecord,
  startImport,
} from './helpers'

const PRODUCTS_PATH = (storeId: string) => `/${storeId}/products`

async function openImportSheet(page: Page, storeId: string) {
  await page.goto(PRODUCTS_PATH(storeId))
  await page.getByRole('button', { name: /^import$/i }).click()
  await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()
}

test.describe('csv import', () => {
  test('imports products through the upload → mapping → progress → results wizard', async ({
    page,
  }) => {
    // Upload + background row processing legitimately take a while.
    test.setTimeout(180_000)

    const creds = await login(page)
    const suffix = Date.now()
    const goodName = `E2E Imported Product ${suffix}`

    await openImportSheet(page, creds.store_id)

    // Rows without name/price are guaranteed row-level failures that feed the
    // failed-rows report without failing the whole import. Thirty of them
    // paginate the failure report (25 per page) so the "next page" control has
    // something to page through.
    const badRows = Array.from({ length: 30 }, (_, i) => {
      const n = String(i + 1).padStart(2, '0')
      return `e2e-import-bad-${n}-${suffix},E2E-IMP-BAD-${n}-${suffix},,`
    })
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'slug,sku,name,price',
          `e2e-import-ok-${suffix},E2E-IMP-OK-${suffix},${goodName},10.00`,
          ...badRows,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    // Mapping step — canonical headers auto-assign, so required fields are
    // already satisfied and the sample value from the file is shown.
    // (CardTitle renders a div, so match by text rather than heading role.)
    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(`e2e-import-ok-${suffix}`)).toBeVisible()

    await startImport(page)

    // Progress → results, driven entirely by the 2s poll.
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/30 failed/i).first()).toBeVisible()

    // Failure report: broken rows are listed (paginated — 30 rows, 2 pages)
    // and their raw data is inspectable.
    // exact: true — "Retry failed rows (30)" would otherwise also match.
    await expect(page.getByText('Failed rows', { exact: true })).toBeVisible()
    await expect(page.getByRole('button', { name: /next page/i })).toBeVisible()
    await page
      .getByRole('button', { name: /view row data/i })
      .first()
      .click()
    await expect(page.getByText(`E2E-IMP-BAD-01-${suffix}`)).toBeVisible()

    // Retry re-runs the still-broken row: the wizard flips back into the
    // processing state (retry-pass copy) and completes again with the
    // failure intact.
    await page.getByRole('button', { name: /retry failed rows/i }).click()
    await expect(page.getByText(/retrying failed rows/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByRole('button', { name: /retry failed rows/i })).toBeVisible({
      timeout: 15_000,
    })

    // The good row became a real product, visible through in-app navigation:
    // completion invalidates the products cache, so the list mounted under
    // the wizard is already fresh. (A full-page goto would reset the query
    // cache and mask a stale list.)
    await page.getByRole('button', { name: /view products/i }).click()
    await expect(page.getByText(goodName)).toBeVisible({ timeout: 15_000 })
  })

  // The column separator travels as the import's `delimiter` setting; a
  // semicolon file only maps and imports if the server read it back.
  test('imports a semicolon-separated file', async ({ page }) => {
    test.setTimeout(180_000)

    const creds = await login(page)
    const suffix = Date.now()
    const name = `E2E Semicolon Product ${suffix}`

    await openImportSheet(page, creds.store_id)
    const sheet = page.getByRole('dialog')
    await sheet
      .locator('[data-slot="field"]')
      .filter({ hasText: /^column separator/i })
      .getByRole('combobox')
      .click()
    await page.getByRole('option', { name: /^semicolon/i }).click()
    await sheet
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'slug;sku;name;price',
          `e2e-semicolon-${suffix};E2E-SEMI-${suffix};${name};12.00`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    // Split on the semicolon, every column is its own field with its own
    // sample — read as commas, the whole line would be a single column.
    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(`E2E-SEMI-${suffix}`, { exact: true })).toBeVisible()

    await startImport(page)
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })

    await page.getByRole('button', { name: /view products/i }).click()
    await expect(page.getByText(name)).toBeVisible({ timeout: 15_000 })
  })

  // Customers are validated on save, so a malformed email fails its row
  // instead of creating an account nobody can email.
  test('rejects a customer row with a malformed email', async ({ page }) => {
    test.setTimeout(180_000)

    const creds = await login(page)
    const suffix = Date.now()
    const goodEmail = `e2e-import-customer-${suffix}@example.com`

    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /^import$/i }).click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()

    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile(['email,first_name', `${goodEmail},Valid`, `e2e-not-an-email-${suffix},Invalid`]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await startImport(page)

    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/1 failed/i).first()).toBeVisible()
    await expect(page.getByText(/email is invalid/i).first()).toBeVisible()

    await page.getByRole('button', { name: /view customers/i }).click()
    await expect(page.getByText(goodEmail)).toBeVisible({ timeout: 15_000 })
  })

  // The template offers one column per customer custom field; the import
  // used to drop what was in them.
  test('writes the custom field columns of a customer file', async ({ page }) => {
    test.setTimeout(180_000)

    const creds = await login(page)
    const suffix = Date.now()
    const email = `e2e-import-field-${suffix}@example.com`
    const key = `tier_${suffix}`
    await seedRecord(page, creds, '/custom_field_definitions', {
      namespace: 'e2e',
      key,
      label: `E2E Tier ${suffix}`,
      field_type: 'short_text',
      resource_type: 'customer',
    })

    try {
      await page.goto(`/${creds.store_id}/customers`)
      await page.getByRole('button', { name: /^import$/i }).click()
      await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()
      await page
        .getByRole('dialog')
        .locator('input[type="file"]')
        .setInputFiles(
          csvFile([`email,first_name,custom_field.e2e.${key}`, `${email},Tiered,Gold ${suffix}`]),
        )
      await page.getByRole('button', { name: /^continue$/i }).click()

      await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
      await startImport(page)
      await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })

      await page.getByRole('button', { name: /view customers/i }).click()
      await page.getByText(email).click({ timeout: 15_000 })
      await expandCustomFieldsCard(page)
      await expect(page.getByText(`Gold ${suffix}`)).toBeVisible({ timeout: 15_000 })
    } finally {
      await deleteSeededRecords(page)
    }
  })

  // A Shopify export, chosen as the file format on upload, is mapped without
  // help; the review step checks the whole file before anything is written, and a
  // second run of the same file starts from the first one's mapping.
  test('imports a Shopify products export, then re-imports it without overwriting', async ({
    page,
  }) => {
    test.setTimeout(240_000)

    const creds = await login(page)
    const suffix = Date.now()
    const shirt = `E2E Shopify Shirt ${suffix}`
    const file = () =>
      csvFile([
        'Title,URL handle,Description,Status,SKU,Option1 name,Option1 value,Price,Inventory tracker,Continue selling when out of stock,Weight value (grams)',
        `${shirt},e2e-shopify-shirt-${suffix},<p>Linen</p>,active,E2E-SH-S-${suffix},Size,S,49.00,shopify,deny,250`,
        `,e2e-shopify-shirt-${suffix},,,E2E-SH-M-${suffix},,M,49.00,shopify,deny,260`,
        `E2E Shopify Mug ${suffix},e2e-shopify-mug-${suffix},,draft,E2E-SH-MUG-${suffix},Title,Default Title,18.00,,continue,450`,
      ])

    const uploadShopifyFile = async () => {
      await openImportSheet(page, creds.store_id)
      await page.getByRole('dialog').locator('input[type="file"]').setInputFiles(file())
      await page.getByLabel('File format').click()
      await page.getByRole('option', { name: /shopify products export/i }).click()
      await page.getByRole('button', { name: /^continue$/i }).click()
    }

    await uploadShopifyFile()
    await expect(page.getByLabel('File format')).toHaveText(/shopify products export/i, {
      timeout: 15_000,
    })
    await expect(page.getByLabel('Currency', { exact: true })).toBeVisible()

    await page.getByRole('button', { name: /review import/i }).click()
    await expect(page.getByText(/2 records in 3 rows/i)).toBeVisible({ timeout: 30_000 })
    await expect(page.getByText(/2 new/i)).toBeVisible()
    await expect(page.getByText(/no problems found/i)).toBeVisible()
    // A migration starts silent: no webhook or integration sync per record.
    await expect(
      page.getByRole('switch', { name: /notify integrations about imported records/i }),
    ).not.toBeChecked()

    await page.getByRole('button', { name: /start import/i }).click()
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/3 rows imported · 0 failed/i)).toBeVisible()

    await page.getByRole('button', { name: /view products/i }).click()
    await expect(page.getByText(shirt)).toBeVisible({ timeout: 15_000 })

    // The same file again: its mapping carries over, the products are known,
    // and with "Update existing records" off every row is left alone.
    await uploadShopifyFile()
    await expect(page.getByText(/carried over from your last import/i)).toBeVisible({
      timeout: 15_000,
    })

    await page.getByRole('button', { name: /review import/i }).click()
    await expect(page.getByText(/2 already exist/i)).toBeVisible({ timeout: 30_000 })
    await page.getByRole('switch', { name: /update existing records/i }).click()
    await expect(page.getByRole('switch', { name: /update existing records/i })).not.toBeChecked()

    await page.getByRole('button', { name: /start import/i }).click()
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/3 skipped/i)).toBeVisible()
  })

  test('blocks starting until required fields are mapped', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()

    await openImportSheet(page, creds.store_id)

    // No `price` column at all — a required schema field stays unmapped.
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'slug,sku,name',
          `e2e-import-nomap-${suffix},E2E-IMP-NM-${suffix},No Price ${suffix}`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /review import/i })).toBeDisabled()
    await expect(page.getByText(/map the required fields to continue/i)).toBeVisible()

    // The import history lists the abandoned mapping-state import too, and a
    // row click re-opens the wizard dialog right where the user left off.
    await page.goto(`/${creds.store_id}/settings/imports`)
    await expect(page.getByText(/^IM\d+/).first()).toBeVisible({ timeout: 15_000 })
    await page
      .getByText(/^IM\d+/)
      .first()
      .click()
    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
  })
})
