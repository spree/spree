import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { csvFile, FIXTURE_INVENTORY_PRODUCT, FIXTURE_INVENTORY_SKU, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const stamp = Date.now()
const importedNumber = `E2E${stamp}`

let fixture: { order_id: string; import_id: string }

// One completed orders import with one historical order on it, written the
// way the import writes one. Seeded once: each bootstrap restarts FactoryBot
// sequences.
test.beforeAll(() => {
  test.setTimeout(120_000)
  fixture = JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.default
      variant = Spree::Product.find_by!(name: '${FIXTURE_INVENTORY_PRODUCT}').default_variant
      import = Spree::Imports::Orders.new(store: store, user: Spree.admin_user_class.first, status: 'completed')
      import.save!
      result = Spree::Orders::ImportHistorical.call(
        store: store, import: import,
        order: { number: '${importedNumber}', placed_at: 1.month.ago, email: 'imported-${stamp}@example.com',
                 payment_status: 'paid', fulfillment_status: 'unfulfilled' },
        lines: [{ sku: variant.sku, name: variant.name, quantity: 1, price: BigDecimal('10') }]
      )
      raise result.error.to_s if result.failure?

      order = result.value[:order]
      import.rows.create!(row_number: 1, status: 'completed', item: order, data: '{}')
      puts({ order_id: order.prefixed_id, import_id: import.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  )
})

test.describe('historical order import', () => {
  test('an imported order is marked and offers only refunds, cancellation and shipping', async ({
    page,
  }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/orders/${fixture.order_id}`)

    await expect(page.getByText('Imported', { exact: true })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('link', { name: /^edit/i })).toHaveCount(0)
    await expect(page.getByText(/no returns for this order/i)).toHaveCount(0)
    await expect(page.getByText(/no exchanges for this order/i)).toHaveCount(0)
    await expect(page.getByRole('button', { name: /upload invoice/i })).toHaveCount(0)

    await page.getByRole('button', { name: /more actions/i }).click()
    await expect(page.getByRole('menuitem', { name: /resend confirmation/i })).toHaveCount(0)
    await expect(page.getByRole('menuitem', { name: /^cancel/i })).toBeVisible()
  })

  test('imports orders after mapping their payment provider', async ({ page }) => {
    test.setTimeout(180_000)
    const creds = await login(page)
    const number = `E2EIMP${stamp}`

    await page.goto(`/${creds.store_id}/orders`)
    await page.getByRole('button', { name: /^import$/i }).click()
    await expect(page.getByRole('heading', { name: /import from csv/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .locator('input[type="file"]')
      .setInputFiles(
        csvFile([
          'number,placed_at,email,item_name,item_sku,item_quantity,item_price,total,payment_status,fulfillment_status,payment_gateway',
          `#${number},2024-03-01 10:00,buyer-${stamp}@example.com,Mug,${FIXTURE_INVENTORY_SKU},2,10.00,20.00,paid,fulfilled,old_gateway_${stamp}`,
        ]),
      )
    await page.getByRole('button', { name: /^continue$/i }).click()

    await expect(page.getByText('Payment providers')).toBeVisible({ timeout: 15_000 })
    const start = page.getByRole('button', { name: /start import/i })
    await expect(start).toBeDisabled()

    await page.getByRole('combobox', { name: `Payment method for old_gateway_${stamp}` }).click()
    await page.getByRole('option', { name: 'Record only' }).click()
    await start.click()

    await expect(page.getByText(/import completed/i)).toBeVisible({ timeout: 120_000 })
    await expect(page.getByText('Order numbers', { exact: true })).toBeVisible()
    await expect(page.getByRole('button', { name: /revert import/i })).toBeVisible()
  })

  test('reverting an import deletes the orders it created', async ({ page }) => {
    test.setTimeout(120_000)
    const creds = await login(page)

    await page.goto(`/${creds.store_id}/settings/imports?import=${fixture.import_id}`)
    await page.getByRole('button', { name: /revert import/i }).click()
    const dialog = page.getByRole('alertdialog').or(page.getByRole('dialog').last())
    await dialog.getByRole('button', { name: /revert import/i }).click()

    await expect(page.getByText('Import reverted')).toBeVisible({ timeout: 60_000 })

    await page.goto(`/${creds.store_id}/orders/${fixture.order_id}`)
    await expect(page.getByText(/couldn.t load|failed to load|not found/i).first()).toBeVisible({
      timeout: 15_000,
    })
  })
})
