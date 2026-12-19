import { expect, test } from '@playwright/test'
import {
  csvFile,
  FIXTURE_SELLER_WRITER_EMAIL,
  SELLER_PANEL,
  sellerApiHeaders,
  sellerLogin,
} from './helpers'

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
    const sku = `E2E-SSTOCK-${suffix}`
    const shelf = `E2E Seller Shelf ${suffix}`
    const name = `E2E Seller Stocked ${suffix}`
    const api = `${SELLER_PANEL}/api/v3/seller`
    const headers = await sellerApiHeaders(page)

    const location = await page.request.post(`${api}/stock_locations`, {
      headers,
      data: { name: shelf },
    })
    expect(location.ok(), await location.text()).toBeTruthy()
    const locationId = ((await location.json()) as { id: string }).id
    const product = await page.request.post(`${api}/products`, {
      headers,
      data: { name, variants: [{ sku, options: [], track_inventory: true }] },
    })
    expect(product.ok(), await product.text()).toBeTruthy()
    const productId = ((await product.json()) as { id: string }).id

    try {
      await page.goto(`${home}/products`)
      await page.getByRole('button', { name: /^import stock$/i }).click()
      await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()

      await page
        .getByRole('dialog')
        .locator('input[type="file"]')
        .setInputFiles(
          csvFile(['sku,stock_location,count_on_hand', `${sku},${shelf},4`, `${sku},Nowhere,4`]),
        )
      await page.getByRole('button', { name: /^continue$/i }).click()

      await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
      await expect(page.getByText(/^count on hand/i).first()).toBeVisible()
      await page.getByRole('button', { name: /start import/i }).click()

      await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 60_000 })
      // The seller's own location takes the count; one it lacks fails the row.
      await expect(page.getByText(/1 failed/i).first()).toBeVisible()

      await page.goto(`${home}/products`)
      await expect(
        page
          .getByRole('row')
          .filter({ hasText: name })
          .getByText(/^4 in stock$/i),
      ).toBeVisible({ timeout: 15_000 })
    } finally {
      // The fixture seller is shared, so its records must not pile up.
      await page.request.delete(`${api}/products/${productId}`, { headers })
      await page.request.delete(`${api}/stock_locations/${locationId}`, { headers })
    }
  })
})
