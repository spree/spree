import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import {
  addRecordFilter,
  addTextFilter,
  FIXTURE_INVENTORY_PRODUCT,
  FIXTURE_TRANSFER_PRODUCT,
  FIXTURE_TRANSFER_SKU,
  login,
  narrowQuickFilter,
  searchList,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const stamp = Date.now()
const abandonedEmail = `e2e-abandoned-${stamp}@example.com`
const activeEmail = `e2e-active-${stamp}@example.com`
const completedEmail = `e2e-completed-${stamp}@example.com`
const memberEmail = `e2e-member-${stamp}@example.com`
const guestName = `Guest${stamp}`

let fixture: {
  customer_id: string
  abandoned_id: string
  active_id: string
  guest_id: string
  completed_id: string
}

// One cart of each kind: abandoned by a customer, abandoned by a signed-in
// customer whose cart has no email of its own, abandoned by a guest who never
// gave one, still active, and completed. All but the last are listed; a
// completed cart is read through its order.
test.beforeAll(() => {
  test.setTimeout(120_000)
  fixture = JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.default
      variant = Spree::Product.find_by!(name: '${FIXTURE_INVENTORY_PRODUCT}').default_variant
      address = ->(lastname) {
        Spree::Address.create!(firstname: 'Ada', lastname: lastname, address1: '1 Main St', city: 'Boston', zipcode: '02110',
                               phone: '5551234567', country_code: 'US', state_code: 'MA')
      }
      customer = Spree.customer_class.create!(email: '${abandonedEmail}', password: 'spree123', password_confirmation: 'spree123')
      other_variant = Spree::Product.find_by!(name: '${FIXTURE_TRANSFER_PRODUCT}').default_variant
      new_cart = ->(item: variant, **attributes) {
        Spree::Cart.create!(store: store, currency: store.default_currency, **attributes).tap do |cart|
          cart.line_items.create!(variant: item, quantity: 2)
          cart.recalculate_totals!
        end
      }
      abandoned = new_cart.call(email: '${abandonedEmail}', customer: customer, bill_address: address.call('Abandoned${stamp}'))
      abandoned.update_columns(created_at: 3.days.ago, updated_at: 2.days.ago)
      member = Spree.customer_class.create!(email: '${memberEmail}', password: 'spree123', password_confirmation: 'spree123')
      new_cart.call(customer: member).update_columns(created_at: 3.days.ago, updated_at: 2.days.ago)
      guest = new_cart.call(bill_address: address.call('${guestName}'))
      guest.update_columns(created_at: 26.hours.ago, updated_at: 25.hours.ago)
      active = new_cart.call(email: '${activeEmail}', item: other_variant)
      completed = new_cart.call(email: '${completedEmail}')
      completed.update_columns(completed_at: 2.days.ago, updated_at: 2.days.ago)
      puts({ customer_id: customer.prefixed_id, abandoned_id: abandoned.prefixed_id, active_id: active.prefixed_id,
             guest_id: guest.prefixed_id, completed_id: completed.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  )
})

async function openCarts(page: Page) {
  const creds = await login(page)
  await page.goto(`/${creds.store_id}/orders/carts`)
  await expect(page.getByRole('heading', { name: /^carts$/i })).toBeVisible({ timeout: 15_000 })
  return creds
}

test.describe('Carts', () => {
  test('lists active and abandoned carts, links each to its page, and filters by status and contact', async ({
    page,
  }) => {
    await openCarts(page)

    await searchList(page, /search by email/i, String(stamp))
    const abandonedRow = page.getByRole('row').filter({ hasText: abandonedEmail })
    await expect(abandonedRow).toBeVisible({ timeout: 15_000 })
    await expect(abandonedRow).toContainText(`Ada Abandoned${stamp}`)
    await expect(abandonedRow).toContainText(/abandoned/i)
    await expect(abandonedRow.getByRole('link', { name: abandonedEmail })).toHaveAttribute(
      'href',
      new RegExp(`/orders/carts/${fixture.abandoned_id}$`),
    )
    await expect(page.getByRole('row').filter({ hasText: activeEmail })).toContainText(/active/i)
    // A signed-in customer's cart reads by the account's email.
    await expect(page.getByRole('link', { name: memberEmail })).toBeVisible()
    await expect(page.getByText(completedEmail)).toHaveCount(0)

    await narrowQuickFilter(page, /status/i, /abandoned/i)
    await expect(page.getByText(activeEmail)).toHaveCount(0)
    await expect(abandonedRow).toBeVisible()

    // A guest who never gave an email has no contact. Narrowed to abandoned
    // carts too, so the guest stays on the first page however many carts the
    // database holds.
    await page.getByPlaceholder(/search by email/i).fill('')
    await narrowQuickFilter(page, /contact/i, /without email/i)
    await expect(page.getByRole('row').filter({ hasText: `Ada ${guestName}` })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(abandonedEmail)).toHaveCount(0)
    await expect(page.getByText(completedEmail)).toHaveCount(0)

    // A guest without an email is found by the number the list shows.
    const guestNumber = fixture.guest_id.replace(/^cart_/, '')
    await searchList(page, /search by email/i, guestNumber)
    await expect(page.getByRole('link', { name: guestNumber })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('row')).toHaveCount(2)
  })

  test('opens a cart from the list, with its status, items and contact', async ({ page }) => {
    const creds = await openCarts(page)
    await searchList(page, /search by email/i, abandonedEmail)
    await page.getByRole('link', { name: abandonedEmail }).click()

    await expect(page.getByRole('heading', { name: abandonedEmail })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/^abandoned$/i).first()).toBeVisible()
    // The draft order page's item rows: the product, then its price × quantity.
    await expect(page.getByText(FIXTURE_INVENTORY_PRODUCT)).toBeVisible()
    await expect(page.getByText(/× 2$/)).toBeVisible()
    await expect(page.locator(`a[href$="/customers/${fixture.customer_id}"]`)).toBeVisible()
    await expect(page.getByText(/not agreed at checkout/i)).toBeVisible()

    // A cart that became an order is read on the order, not here.
    await page.goto(`/${creds.store_id}/orders/carts/${fixture.completed_id}`)
    await expect(page.getByText(/^cart not found$/i)).toBeVisible({ timeout: 15_000 })
  })

  test("filters by an item's SKU and by customer, as the draft order list does", async ({
    page,
  }) => {
    await openCarts(page)
    await searchList(page, /search by email/i, String(stamp))
    await expect(page.getByRole('row').filter({ hasText: abandonedEmail })).toBeVisible({
      timeout: 15_000,
    })

    await addTextFilter(page, /^sku$/i, /^contains$/i, FIXTURE_TRANSFER_SKU)
    await expect(page.getByRole('row').filter({ hasText: activeEmail })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(abandonedEmail)).toHaveCount(0)

    await page.goto(page.url().replace(/[?&]filters=[^&]*/, ''))
    await searchList(page, /search by email/i, String(stamp))
    await addRecordFilter(page, /^customer$/i, abandonedEmail)
    await expect(page.getByRole('row').filter({ hasText: abandonedEmail })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(activeEmail)).toHaveCount(0)
    await expect(page.getByText(memberEmail)).toHaveCount(0)
  })

  test('exports the carts the list shows, with their status', async ({ page }) => {
    test.setTimeout(90_000)
    await openCarts(page)
    await searchList(page, /search by email/i, String(stamp))
    await expect(page.getByRole('row').filter({ hasText: abandonedEmail })).toBeVisible({
      timeout: 15_000,
    })
    await narrowQuickFilter(page, /status/i, /abandoned/i)
    await expect(page.getByText(activeEmail)).toHaveCount(0)

    await page.getByRole('button', { name: /^export$/i }).click()
    const dialog = page.getByRole('dialog')
    const download = page.waitForEvent('download', { timeout: 60_000 })
    await dialog.getByRole('button', { name: /^export$/i }).click()
    const csv = readFileSync(await (await download).path(), 'utf-8')

    expect(csv).toContain(`${fixture.abandoned_id},abandoned,${abandonedEmail}`)
    expect(csv).toContain(memberEmail)
    expect(csv).not.toContain(fixture.active_id)
    expect(csv).not.toContain(fixture.guest_id)
    expect(csv).not.toContain(completedEmail)
  })
})
