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
          'slug,sku,name,price,tax_category,image1_src,collections',
          `e2e-seller-import-${suffix},E2E-SIMP-${suffix},E2E Seller Import ${suffix},10.00,Clothing,https://example.com/a.jpg,Summer`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(dialog.getByText(`e2e-seller-import-${suffix}`)).toBeVisible()
    await expect(dialog.getByText('Product Type', { exact: true })).toBeVisible()
    await expect(dialog.getByText('Tax Category', { exact: true })).toHaveCount(0)
    await expect(dialog.getByText('Image 1 URL', { exact: true })).toHaveCount(0)
    await expect(dialog.getByText('Collections', { exact: true })).toHaveCount(0)
  })

  // Stock counts are the seller's own to import, for their own variants and
  // locations; the server narrows the rows to those.
  test('imports stock levels from the products list', async ({ page }) => {
    test.setTimeout(90_000)

    const home = await sellerLogin(page, FIXTURE_SELLER_WRITER_EMAIL)
    const suffix = Date.now()

    await page.goto(`${home}/products`)
    await page.getByRole('button', { name: /^import stock$/i }).click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()

    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile(['sku,stock_location,count_on_hand', `E2E-SSTOCK-${suffix},Nowhere,4`]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/^count on hand/i).first()).toBeVisible()
    await page.getByRole('button', { name: /start import/i }).click()

    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 60_000 })
    await expect(page.getByText(/1 failed/i).first()).toBeVisible()
  })
})
