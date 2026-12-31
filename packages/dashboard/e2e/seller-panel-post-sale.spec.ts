import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import {
  adminRequest,
  createShippedOrder,
  FIXTURE_LEDGER_SELLER,
  login,
  sellerLogin,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

test.describe('seller panel — returns, exchanges and claims', () => {
  test('lists a return and a claim across orders, each opening its order', async ({ page }) => {
    test.slow()
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 2)
    // A seller's order only comes out of a split checkout, so this one is
    // handed to the fixture seller.
    runRailsBootstrap(
      `
      seller = Spree::Seller.find_by!(name: '${FIXTURE_LEDGER_SELLER}')
      Spree::Order.find_by!(number: '${order.number}').update_columns(seller_id: seller.id)
      puts JSON.generate(ok: true)
      `,
      railsEnv,
    )
    const { fulfillments } = await adminRequest<{
      fulfillments: { fulfillment_items: { id: string; line_item_id: string }[] }[]
    }>(page, creds, 'get', `/orders/${order.id}?expand=fulfillments.fulfillment_items`)
    const unit = fulfillments[0].fulfillment_items[0]
    const opened = {
      Returns: await adminRequest<{ number: string }>(
        page,
        creds,
        'post',
        `/orders/${order.id}/returns`,
        { items: [{ fulfillment_item_id: unit.id, quantity: 1 }] },
      ),
      Claims: await adminRequest<{ number: string }>(
        page,
        creds,
        'post',
        `/orders/${order.id}/claims`,
        { items: [{ line_item_id: unit.line_item_id, quantity: 1 }] },
      ),
    }

    const home = await sellerLogin(page)
    for (const [name, record] of Object.entries(opened)) {
      await page.goto(`${home}/orders`)
      await page.getByRole('link', { name, exact: true }).click()
      await expect(page.getByRole('heading', { name, level: 1 })).toBeVisible({ timeout: 15_000 })

      const row = page.getByRole('row').filter({ hasText: record.number })
      await expect(row).toContainText(order.number, { timeout: 15_000 })
      await row.getByRole('link', { name: record.number }).click()
      await expect(
        page.getByRole('heading', { name: new RegExp(order.number), level: 1 }),
      ).toBeVisible({ timeout: 15_000 })
    }

    await page.goto(`${home}/exchanges`)
    await expect(page.getByRole('heading', { name: 'Exchanges', level: 1 })).toBeVisible({
      timeout: 15_000,
    })
  })
})
