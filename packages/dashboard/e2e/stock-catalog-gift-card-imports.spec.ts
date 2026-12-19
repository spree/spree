import { expect, type Page, test } from '@playwright/test'
import { csvFile, deleteSeededRecords, type E2ELoginSession, login, seedRecord } from './helpers'

/**
 * Stock levels, catalogs and gift cards each have an import of their own,
 * started from their own list. Each test uploads a file, lets the wizard
 * auto-map it, and checks the records it wrote on that list.
 */

async function runImport(page: Page, path: string, rows: string[]) {
  await page.goto(path)
  await page.getByRole('button', { name: /^import$/i }).click()
  await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()
  await page.getByRole('dialog').locator('input[type="file"]').setInputFiles(csvFile(rows))
  await page.getByRole('button', { name: /^continue$/i }).click()

  await expect(page.getByText('Map columns')).toBeVisible({ timeout: 15_000 })
  await page.getByRole('button', { name: /start import/i }).click()
  await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
}

async function seedProduct(page: Page, creds: E2ELoginSession, sku: string) {
  await seedRecord(page, creds, '/products', {
    name: `E2E Import Target ${sku}`,
    status: 'active',
    prices: [{ amount: '20.00', currency: 'USD' }],
    variants: [{ options: [], sku, track_inventory: true }],
  })
}

test.describe('stock, catalog and gift card imports', () => {
  test.afterEach(async ({ page }) => {
    await deleteSeededRecords(page)
  })

  test('sets stock counts per location from a file', async ({ page }) => {
    test.setTimeout(180_000)
    const creds = await login(page)
    const suffix = Date.now()
    const sku = `E2E-STOCK-${suffix}`
    const location = `E2E Imported Shelf ${suffix}`
    await seedRecord(page, creds, '/stock_locations', { name: location })
    await seedProduct(page, creds, sku)

    await runImport(page, `/${creds.store_id}/inventory`, [
      'sku,stock_location,count_on_hand',
      `${sku},${location},17`,
    ])
    await expect(page.getByText(/0 failed/i).first()).toBeVisible()

    await page.getByRole('button', { name: /view stock levels/i }).click()
    await page.getByPlaceholder(/search sku or product/i).fill(sku)
    const row = page.getByRole('row').filter({ hasText: location })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row).toContainText('17')
  })

  test('fails a stock row naming a location the store does not have', async ({ page }) => {
    test.setTimeout(180_000)
    const creds = await login(page)
    const sku = `E2E-STOCK-MISSING-${Date.now()}`
    await seedProduct(page, creds, sku)

    await runImport(page, `/${creds.store_id}/inventory`, [
      'sku,stock_location,count_on_hand',
      `${sku},Nowhere Warehouse,3`,
    ])

    await expect(page.getByText(/1 failed/i).first()).toBeVisible()
    await expect(page.getByText(/no stock location named Nowhere Warehouse/i).first()).toBeVisible()
  })

  test('creates an inactive catalog with the products and prices of a file', async ({ page }) => {
    test.setTimeout(180_000)
    const creds = await login(page)
    const suffix = Date.now()
    const sku = `E2E-CATALOG-${suffix}`
    const catalog = `E2E Imported Catalog ${suffix}`
    await seedProduct(page, creds, sku)

    await runImport(page, `/${creds.store_id}/products/catalogs`, [
      'catalog,sku,price',
      `${catalog},${sku},12.50`,
    ])

    await page.getByRole('button', { name: /view catalogs/i }).click()
    const row = page.getByRole('row').filter({ hasText: catalog })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row).toContainText(/inactive/i)
  })

  test("imports gift cards from the file Spree's own gift card export writes", async ({ page }) => {
    test.setTimeout(180_000)
    const creds = await login(page)
    const code = `E2EGC${Date.now()}`

    await runImport(page, `/${creds.store_id}/loyalty/gift-cards`, [
      'Code,Amount,Amount Used,Amount Remaining,Currency,Status,Expires At,Customer Email',
      `${code},$50.00,$20.00,$30.00,USD,partially_redeemed,2030-06-30,`,
    ])
    await expect(page.getByText(/0 failed/i).first()).toBeVisible()

    await page.getByRole('button', { name: /view gift cards/i }).click()
    await expect(page.getByText(code).first()).toBeVisible({ timeout: 15_000 })
  })
})
