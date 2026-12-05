import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { createPlacedOrder, login, openRowMenu } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

interface SeededOrder {
  order_id: string
  file_name: string
}

interface Seeded {
  store_id: string
  orders: SeededOrder[]
  returnable: { sku: string; name: string; file_name: string }
}

// Completed orders in a store of its own, each with one download, and a
// product with a download in the default store that the promo customer can
// buy, ship and return. Seeded in one process: factory sequences restart per
// process and would collide.
function seedDownloads(labels: string[]): Seeded {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      require 'factory_bot'
      require 'spree/testing_support/factories'
      Spree::Events.disable!
      include FactoryBot::Syntax::Methods
      store = create(:store, name: 'ZZ Downloads ${stamp}')
      store.add_user(Spree.admin_user_class.first!, Spree::Role.default_admin_role(store))
      Spree::Current.store = store
      create(:stock_location, store: store)
      orders = ${JSON.stringify(labels)}.map do |label|
        product = create(:product, store: store, name: "E2E Download #{label} ${stamp}")
        order = create(:completed_order_with_totals, store: store, variants: [product.default_variant])
        line_item = order.line_items.first
        file_name = "e2e-#{label}-${stamp}.txt"
        asset = build(:digital_asset, variant: line_item.variant)
        asset.attachment.attach(io: StringIO.new('chapter one'), filename: file_name, content_type: 'text/plain')
        asset.save!
        create(:digital_link, line_item: line_item, digital_asset: asset)
        { order_id: order.prefixed_id, file_name: file_name }
      end
      default_store = Spree::Store.default
      Spree::Current.store = default_store
      promo = Spree::Variant.find_by!(sku: 'E2E-PROMO').product
      returnable = create(:product, store: default_store, name: "E2E Course ${stamp}", sku: "E2E-COURSE-${stamp}",
                          price: 30, tax_category: promo.tax_category)
      promo.publications.each { |publication| returnable.publications.find_or_create_by!(channel: publication.channel) }
      returnable.default_variant.stock_levels.each { |level| level.set_count_on_hand(10) }
      returnable_file = "e2e-course-${stamp}.txt"
      course = build(:digital_asset, variant: returnable.default_variant)
      course.attachment.attach(io: StringIO.new('lesson one'), filename: returnable_file, content_type: 'text/plain')
      course.save!
      puts JSON.generate(store_id: store.prefixed_id, orders: orders,
                         returnable: { sku: returnable.default_variant.sku, name: returnable.name, file_name: returnable_file })
      `,
      railsEnv,
    ),
  )
}

function downloadsCard(page: Page) {
  return page
    .locator('[data-slot="card"]')
    .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^Downloads$/ }) })
}

test.describe('order downloads', () => {
  let seeded: Seeded

  test.beforeAll(() => {
    test.setTimeout(120_000)
    seeded = seedDownloads(['cancel', 'manual'])
  })

  test('refunding a return of the item revokes its download', async ({ page }) => {
    test.slow()
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, {
      sku: seeded.returnable.sku,
      quantity: 1,
    })
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const row = downloadsCard(page).locator('tr').filter({ hasText: seeded.returnable.file_name })
    await expect(row.getByText('Available', { exact: true })).toBeVisible({ timeout: 15_000 })

    const returns = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /^returns/i }) })
      .first()
    const recordAction = async (action: RegExp) => {
      await returns.getByRole('button', { name: /^actions$/i }).click()
      await page.getByRole('menuitem', { name: action }).click()
    }

    await returns.getByRole('button', { name: /new return/i }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('spinbutton', { name: new RegExp(seeded.returnable.name) }).fill('1')
    await dialog.locator('#reason-return-reasons').click()
    await page.getByRole('option', { name: 'Damaged/Defective' }).click()
    await dialog.getByRole('button', { name: /new return/i }).click()
    await expect(returns.getByText(/^requested$/i)).toBeVisible({ timeout: 15_000 })

    await recordAction(/^approve$/i)
    await expect(returns.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })
    await recordAction(/receive items/i)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /receive items/i })
      .click()
    await expect(returns.getByText(/^received$/i)).toBeVisible({ timeout: 15_000 })
    await recordAction(/^refund$/i)
    await page.locator('#refund-method').click()
    await page.getByRole('option', { name: /store credit/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^refund$/i })
      .click()
    await expect(
      returns.locator('[data-slot="status-badge"]').filter({ hasText: /^refunded$/i }),
    ).toBeVisible({ timeout: 15_000 })

    await expect(row.getByText('Revoked', { exact: true })).toBeVisible({ timeout: 15_000 })
  })

  test('canceling the order revokes its downloads', async ({ page }) => {
    const { order_id, file_name: fileName } = seeded.orders[0]
    await login(page)

    await page.goto(`/${seeded.store_id}/orders/${order_id}`)
    const row = downloadsCard(page).locator('tr').filter({ hasText: fileName })
    await expect(row.getByText('Available', { exact: true })).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /cancel order/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^cancel order$/i })
      .click()
    await expect(page.getByText(/^order canceled$/i)).toBeVisible({ timeout: 15_000 })

    await expect(row.getByText('Revoked', { exact: true })).toBeVisible({ timeout: 15_000 })
  })

  test('revokes a download link and restores it', async ({ page }) => {
    const { order_id, file_name: fileName } = seeded.orders[1]
    await login(page)

    await page.goto(`/${seeded.store_id}/orders/${order_id}`)

    const row = downloadsCard(page).locator('tr').filter({ hasText: fileName })
    await expect(row.getByText('Available', { exact: true })).toBeVisible({ timeout: 15_000 })

    await openRowMenu(page, fileName)
    await page.getByRole('menuitem', { name: /^revoke access$/i }).click()
    const revokeDialog = page.getByRole('dialog')
    await expect(
      revokeDialog.getByRole('heading', { name: /revoke download access\?/i }),
    ).toBeVisible()
    await revokeDialog.getByRole('button', { name: /^revoke access$/i }).click()

    await expect(row.getByText('Revoked', { exact: true })).toBeVisible({ timeout: 15_000 })

    // Reset never undoes a revoke, so a revoked link offers Restore alone.
    await openRowMenu(page, fileName)
    await expect(page.getByRole('menuitem', { name: /^revoke access$/i })).toBeHidden()
    await expect(page.getByRole('menuitem', { name: /^reset$/i })).toBeHidden()
    await page.getByRole('menuitem', { name: /^restore access$/i }).click()
    const restoreDialog = page.getByRole('dialog')
    await expect(
      restoreDialog.getByRole('heading', { name: /restore revoked access\?/i }),
    ).toBeVisible()
    await restoreDialog.getByRole('button', { name: /^restore access$/i }).click()

    await expect(row.getByText('Available', { exact: true })).toBeVisible({ timeout: 15_000 })
  })
})
