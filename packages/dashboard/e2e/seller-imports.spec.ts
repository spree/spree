import { expect, test } from '@playwright/test'
import { csvFile, FIXTURE_SELLER_WRITER_EMAIL, sellerLogin } from './helpers'

test.describe('seller panel — imports', () => {
  // A seller's import ignores the columns the seller cannot set by hand, so
  // the mapping step does not offer them.
  test('maps only the columns a seller can import', async ({ page }) => {
    test.setTimeout(90_000)

    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const suffix = Date.now()

    await page.goto(`${home}/products`)
    await page.getByRole('button', { name: /^import$/i }).click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()

    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'slug,sku,name,price,tax_category,image1_src',
          `e2e-seller-import-${suffix},E2E-SIMP-${suffix},E2E Seller Import ${suffix},10.00,Clothing,https://example.com/a.jpg`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(dialog.getByText(`e2e-seller-import-${suffix}`)).toBeVisible()
    await expect(dialog.getByText('Product Type', { exact: true })).toBeVisible()
    await expect(dialog.getByText('Tax Category', { exact: true })).toHaveCount(0)
    await expect(dialog.getByText('Image 1 URL', { exact: true })).toHaveCount(0)
  })

  // A seller gets the operator's flow: the file format on upload, the options
  // the file cannot carry, and the review step. The switch that silences
  // integrations is the operator's alone.
  test('imports a Shopify products export through the review step', async ({ page }) => {
    test.setTimeout(180_000)

    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const suffix = Date.now()

    await page.goto(`${home}/products`)
    await page.getByRole('button', { name: /^import$/i }).click()
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'Title,URL handle,Status,SKU,Option1 name,Option1 value,Price,Inventory tracker,Continue selling when out of stock',
          `E2E Seller Shopify Mug ${suffix},e2e-seller-shopify-mug-${suffix},active,E2E-SSH-${suffix},Title,Default Title,18.00,,continue`,
        ]),
      )
    await page.getByLabel('File format').click()
    await page.getByRole('option', { name: /shopify products export/i }).click()
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByLabel('File format')).toHaveText(/shopify products export/i, {
      timeout: 15_000,
    })
    await expect(page.getByLabel('Currency', { exact: true })).toBeVisible()

    await page.getByRole('button', { name: /review import/i }).click()
    await expect(page.getByText(/1 record in 1 rows?/i)).toBeVisible({ timeout: 30_000 })
    await expect(page.getByText(/1 new/i)).toBeVisible()
    await expect(page.getByRole('switch', { name: /update existing records/i })).toBeChecked()
    await expect(
      page.getByRole('switch', { name: /notify integrations about imported records/i }),
    ).toHaveCount(0)

    await page.getByRole('button', { name: /start import/i }).click()
    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText(/1 rows? imported · 0 failed/i)).toBeVisible()
  })
})
