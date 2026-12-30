import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import {
  addTeammate,
  adminRequest,
  createShippedOrder,
  FIXTURE_LEDGER_OWED_AMOUNT,
  FIXTURE_LEDGER_PAYOUT_AMOUNT,
  FIXTURE_LEDGER_SELLER,
  FIXTURE_PROMO_PRODUCT,
  gotoIndex,
  login,
  openRowMenu,
  TEAMMATE_PASSWORD,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const TRANSFERS_PATH = (storeId: string) => `/${storeId}/sellers/transfers`
const PAYOUTS_PATH = (storeId: string) => `/${storeId}/sellers/payouts`
const STORE_CREDITS_PATH = (storeId: string) => `/${storeId}/loyalty/store-credits`

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

test.describe('seller ledger', () => {
  test('lists what a seller earned', async ({ page }) => {
    const creds = await login(page)
    await page.goto(TRANSFERS_PATH(creds.store_id))

    await expect(page.getByRole('link', { name: FIXTURE_LEDGER_SELLER })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('$120.00').first()).toBeVisible()
  })

  // A seller checking a figure wants the sale behind it, so the order cell is
  // a link rather than text. The same column exists on both panels.
  test('links an earning to the order that produced it', async ({ page }) => {
    const creds = await login(page)
    await page.goto(TRANSFERS_PATH(creds.store_id))

    const orderLink = page
      .getByRole('row')
      .filter({ hasText: FIXTURE_LEDGER_SELLER })
      .getByRole('link', { name: /^R\d+$/ })
      .first()
    await expect(orderLink).toBeVisible({ timeout: 15_000 })

    await orderLink.click()

    await expect(page).toHaveURL(/\/orders\/or_/, { timeout: 15_000 })
  })

  // The queue an operator works on payout day: the built-in provider records
  // what to send and waits to be told the bank transfer went out.
  test('marks a payout as paid, with the reference it went out under', async ({ page }) => {
    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    // Its own payout, so completing it cannot change what another spec reads.
    const owed = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_OWED_AMOUNT).toFixed(2)}` })
    await expect(owed).toBeVisible({ timeout: 15_000 })

    const reference = `BACS-${Date.now()}`
    await owed.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /mark as paid/i }).click()

    await expect(page.getByRole('heading', { name: /mark this payout as paid/i })).toBeVisible()
    await page.getByLabel(/reference/i).fill(reference)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /mark as paid/i })
      .click()

    await expect(page.getByText(reference)).toBeVisible({ timeout: 15_000 })
    await expect(owed.getByText(/completed/i)).toBeVisible({ timeout: 15_000 })
  })

  // Settling is a payouts job, so it needs no settings access. The built-in
  // provider only records the payout, and the prompt leaves the bank transfer
  // to the operator. Cancelled, so the shared seller keeps what it is owed.
  test('a payout operator is told settling sends no money', async ({ page }) => {
    const session = await login(page)
    await gotoIndex(page, `/${session.store_id}/sellers`, /add seller/i)
    await page.getByRole('link', { name: FIXTURE_LEDGER_SELLER, exact: true }).first().click()
    await expect(page.getByRole('heading', { name: FIXTURE_LEDGER_SELLER })).toBeVisible()
    const sellerUrl = page.url()

    const stamp = Date.now()
    const email = `e2e-payouts-${stamp}@example.com`
    const role = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-payouts-${stamp}`,
      permissions: ['read_sellers', 'read_payouts', 'write_payouts'],
    })
    await addTeammate(page, session, email, role.id)

    await login(page, { email, password: TEAMMATE_PASSWORD })
    await page.goto(sellerUrl)
    await page.getByRole('button', { name: /settle now/i }).click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByText(/does not send the money/i)).toBeVisible({ timeout: 15_000 })
    await dialog.getByRole('button', { name: /cancel/i }).click()
    await expect(dialog).toHaveCount(0)
  })

  test('order details name the seller and link to the rest of the purchase', async ({ page }) => {
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 1)
    const { sellerId, groupId } = JSON.parse(
      runRailsBootstrap(
        `
      order = Spree::Order.find_by!(number: '${order.number}')
      seller = Spree::Seller.find_by!(name: '${FIXTURE_LEDGER_SELLER}')
      group = Spree::OrderGroup.create!(store: order.store, currency: order.currency, email: order.email)
      order.update_columns(seller_id: seller.id, order_group_id: group.id)
      puts JSON.generate(sellerId: seller.prefixed_id, groupId: group.prefixed_id)
      `,
        railsEnv,
      ),
    ) as { sellerId: string; groupId: string }

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    const details = page.locator('[data-slot="card"]').filter({ hasText: /^Order details/i })
    await expect(details.getByRole('link', { name: FIXTURE_LEDGER_SELLER })).toHaveAttribute(
      'href',
      new RegExp(`/sellers/${sellerId}$`),
      { timeout: 15_000 },
    )
    await expect(details.getByText('Part of a larger purchase')).toBeVisible()

    await details.getByRole('link', { name: 'View all orders' }).click()
    await expect(page).toHaveURL(new RegExp(groupId))
    await expect(page.getByRole('link', { name: order.number })).toBeVisible({ timeout: 15_000 })
  })

  // The marketplace gave the customer their money back as store credit, so
  // the seller gives back what those goods earned. The ledger row is never
  // rewritten, so the credit it answers for stays as it was issued.
  test('a claim refunded as store credit takes back what the seller earned', async ({ page }) => {
    test.slow()
    const creds = await login(page)
    const order = await createShippedOrder(page, creds.accessToken, 1)
    // A seller's order only comes out of a split checkout, so this one is
    // handed to the fixture seller and credited the way a fulfilled order is.
    runRailsBootstrap(
      `
      order = Spree::Order.find_by!(number: '${order.number}')
      order.update_columns(seller_id: Spree::Seller.find_by!(name: '${FIXTURE_LEDGER_SELLER}').id)
      Spree::SellerTransfers::Create.call(order: order)
      puts JSON.generate(earned: Spree::SellerTransfer.earnings.exists?(order_id: order.id))
      `,
      railsEnv,
    )

    await page.goto(`/${creds.store_id}/orders/${order.id}`)
    const claims = page
      .locator('[data-slot="section"]')
      .filter({ has: page.getByRole('heading', { name: /^claims/i }) })
      .first()
    await page.getByRole('button', { name: /^new claim$/i }).click({ timeout: 15_000 })
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('spinbutton', { name: new RegExp(FIXTURE_PROMO_PRODUCT) }).fill('1')
    await dialog.locator('#reason-claim-reasons').click()
    await page.getByRole('option', { name: 'Never arrived' }).click()
    await dialog.getByRole('button', { name: /new claim/i }).click()
    await expect(claims.getByText(/^open$/i)).toBeVisible({ timeout: 15_000 })

    await claims.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: /^approve$/i }).click()
    await expect(claims.getByText(/^approved$/i)).toBeVisible({ timeout: 15_000 })

    // Store credit is what the dialog offers first.
    await claims.getByRole('button', { name: /^actions$/i }).click()
    await page.getByRole('menuitem', { name: /^resolve$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^resolve$/i })
      .click()
    await expect(claims.getByText(/^resolved$/i)).toBeVisible({ timeout: 15_000 })

    await page.goto(TRANSFERS_PATH(creds.store_id))
    const reversal = page
      .getByRole('row')
      .filter({ hasText: order.number })
      .filter({ hasText: /refund/i })
    await expect(reversal).toBeVisible({ timeout: 15_000 })
    await expect(reversal.getByText(/-\$\d/)).toBeVisible()

    const claim = await adminRequest<{ data: { number: string }[] }>(
      page,
      creds,
      'get',
      `/orders/${order.id}/claims`,
    )
    const memo = `Claim ${claim.data[0].number}`
    await page.goto(STORE_CREDITS_PATH(creds.store_id))
    await page.getByRole('searchbox').fill(memo)
    await expect(page.locator('tr').filter({ hasText: memo })).toHaveCount(1, { timeout: 15_000 })

    // Its memo is still the merchant's to correct.
    const editedMemo = `${memo} for a lost parcel`
    await openRowMenu(page, memo)
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    const editDialog = page.getByRole('dialog')
    await editDialog.getByLabel(/memo/i).fill(editedMemo)
    await editDialog.getByRole('button', { name: /^save$/i }).click()
    await expect(page.locator('tr').filter({ hasText: editedMemo })).toHaveCount(1, {
      timeout: 15_000,
    })

    await openRowMenu(page, editedMemo)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(page.getByText(/seller's earning was reduced/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('tr').filter({ hasText: editedMemo })).toHaveCount(1)
  })

  // The itemisation is what makes a settlement auditable — a figure on a bank
  // statement has to trace back to the sales behind it.
  test('a payout itemises the earnings it covers', async ({ page }) => {
    const creds = await login(page)
    await page.goto(PAYOUTS_PATH(creds.store_id))

    // The settled payout, picked by its amount: the seller has more than one
    // row here, so the seller name alone names both.
    const row = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_PAYOUT_AMOUNT).toFixed(2)}` })
    await expect(row).toBeVisible({ timeout: 15_000 })

    // The date cell is the payout's own link; the seller cell goes to the
    // seller. Both live on the row, so this picks the one under test.
    await row.locator('[data-payout-id]').first().click()

    await expect(page.getByText(/covers 1 earning/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('heading', { name: '$120.00' })).toBeVisible()
  })
})
