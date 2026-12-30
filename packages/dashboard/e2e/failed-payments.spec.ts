import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_BOGUS_GATEWAY, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

// A card declined at checkout leaves the payment session failed, and the buyer
// pays the same session again with another card. The decline is kept as a
// failed payment so the Failed payments report counts it.

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// A placed order of the test's own, paid through a session the gateway first
// declined. Driven through the gateway webhook workflow: a real decline needs
// a provider's checkout.
function seedDeclinedThenPaidOrder() {
  const stamp = Date.now()
  return JSON.parse(
    runRailsBootstrap(
      `
      store = Spree::Store.find_by!(code: 'e2e-nl')
      bogus = store.payment_methods.find_by!(name: '${FIXTURE_BOGUS_GATEWAY}')
      order = Spree::Order.create!(store: store, currency: 'EUR', email: 'e2e-declined-${stamp}@example.com', status: 'placed', completed_at: Time.current, total: 20)
      session = Spree::PaymentSessions::Bogus.create!(order: order, payment_method: bogus, amount: 20, currency: 'EUR', status: 'pending', external_id: 'BGS-DECLINED-${stamp}')
      Spree::Payments::HandleWebhook.call(payment_method: bogus, action: :failed, payment_session: session, metadata: { 'failure_kind' => 'insufficient_funds', 'reason' => 'Your card has insufficient funds.', 'reason_code' => 'insufficient_funds' })
      Spree::Payments::HandleWebhook.call(payment_method: bogus, action: :captured, payment_session: session.reload)
      puts({ order_id: order.prefixed_id }.to_json)
    `,
      railsEnv,
    ),
  ) as { order_id: string }
}

// The Bogus gateway's count in the Failed payments report, 0 while it has no
// row. Read before and after seeding, so failures other specs left in the same
// database cannot make the check pass.
async function failedPaymentsCount(page: Page, storeId: string): Promise<number> {
  await page.goto(`/${storeId}/reports`)
  // Not the Failed payments by reason or by type reports listed beside it.
  await page.getByRole('link', { name: /^failed payments(?! by )\b/i }).click({ timeout: 15_000 })
  await expect(page.getByRole('heading', { name: /^failed payments$/i })).toBeVisible({
    timeout: 15_000,
  })
  const table = page.getByTestId('report-table')
  await expect(table.or(page.getByText(/no data for this period/i))).toBeVisible({
    timeout: 15_000,
  })
  if (!(await table.isVisible())) return 0

  // Found by metric rather than its label: the label is the backend's, in the
  // store's locale, and this store is Dutch.
  const headers = table.getByRole('columnheader')
  const metrics = await headers.evaluateAll((cells) =>
    cells.map((cell) => cell.getAttribute('data-metric')),
  )
  const column = metrics.indexOf('payments_failed')
  expect(
    column,
    `payments_failed column in ${(await headers.allTextContents()).join(', ')}`,
  ).toBeGreaterThanOrEqual(0)
  const row = table.getByRole('row').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
  if ((await row.count()) === 0) return 0

  return Number((await row.getByRole('cell').nth(column).textContent())?.replace(/\D/g, ''))
}

test.describe('a card declined before the payment went through', () => {
  // Seeding boots Rails once per test.
  test.describe.configure({ timeout: 90_000 })

  test('shows the decline on the order and counts it in the Failed payments report', async ({
    page,
  }) => {
    const creds = await login(page)
    const failedBefore = await failedPaymentsCount(page, creds.comma_store_id)
    const { order_id: orderId } = seedDeclinedThenPaidOrder()

    await page.goto(`/${creds.comma_store_id}/orders/${orderId}`)
    const paymentRows = page.getByTestId('payment-item').filter({ hasText: FIXTURE_BOGUS_GATEWAY })
    await expect(paymentRows).toHaveCount(2, { timeout: 15_000 })
    // Each payment's status badge.
    const withStatus = (status: string) =>
      paymentRows.filter({ has: page.getByText(status, { exact: true }) })
    await expect(withStatus('failed')).toHaveCount(1)
    await expect(withStatus('completed')).toHaveCount(1)

    // The list names the reason; the payment's details explain it and add the provider's words and code.
    const failedRow = withStatus('failed')
    await expect(failedRow.getByTestId('payment-row-failure')).toHaveText('Insufficient funds')
    await expect(failedRow).not.toContainText('Your card has insufficient funds.')
    await failedRow.getByRole('button').first().click()
    const refusal = page.getByTestId('payment-refusals')
    await expect(refusal.getByTestId('payment-failure-reason')).toHaveText('Insufficient funds')
    await expect(refusal.getByTestId('payment-failure-description')).toContainText(
      "didn't have enough money",
    )
    const gatewayWords = refusal.getByTestId('payment-gateway-refusals')
    await expect(gatewayWords.getByRole('term')).toHaveText([
      `Message from ${FIXTURE_BOGUS_GATEWAY}`,
      'Code',
    ])
    await expect(gatewayWords.getByRole('definition')).toHaveText([
      'Your card has insufficient funds.',
      'insufficient_funds',
    ])
    await page.keyboard.press('Escape')

    expect(await failedPaymentsCount(page, creds.comma_store_id)).toBe(failedBefore + 1)
  })
})
