import { expect, test } from '@playwright/test'
import { createPlacedOrder, login } from './helpers'

const HOME_PATH = (storeId: string) => `/${storeId}`

test.describe('home dashboard', () => {
  test('renders KPI tiles with the comparison chart', async ({ page }) => {
    const creds = await login(page)
    await page.goto(HOME_PATH(creds.store_id))

    await expect(page.getByRole('heading', { name: /^home$/i })).toBeVisible({
      timeout: 15_000,
    })

    // KPI metric tiles (buttons that switch the chart metric)
    await expect(page.getByRole('button', { name: /total sales/i })).toBeVisible()
    await expect(page.getByRole('button', { name: /^orders\b/i })).toBeVisible()
    await expect(page.getByRole('button', { name: /average order value/i })).toBeVisible()
    await expect(page.getByRole('button', { name: /units sold/i })).toBeVisible()

    // Comparison legend under the chart
    await expect(page.getByText(/^this period$/i)).toBeVisible()
    await expect(page.getByText(/^previous period$/i)).toBeVisible()

    // Switching the active metric keeps the chart rendered
    await page.getByRole('button', { name: /^orders\b/i }).click()
    await expect(page.getByText(/^this period$/i)).toBeVisible()
  })

  test('says when the period has too little data for a trend', async ({ page }) => {
    const creds = await login(page)
    // The chart query answers with one day of sales; the rest of the period
    // is empty, as on a store that has just opened.
    await page.route('**/api/v3/admin/reporting/query', async (route) => {
      const response = await route.fetch().catch(() => null)
      // The page cancels a query it no longer needs, which disposes its response.
      const result = await response?.json().catch(() => null)
      if (!response || !result) return route.abort().catch(() => {})
      if (!Array.isArray(result.rows) || result.rows.length < 2) return route.fulfill({ response })
      const zeroed = (row: { metrics: Record<string, { value: unknown }> }) => ({
        ...row,
        metrics: Object.fromEntries(
          Object.entries(row.metrics).map(([name, metric]) => [name, { ...metric, value: '0' }]),
        ),
      })
      result.rows = result.rows.map((row: never, index: number) =>
        index === result.rows.length - 1 ? row : zeroed(row),
      )
      await route.fulfill({ response, json: result })
    })

    await page.goto(HOME_PATH(creds.store_id))

    await expect(page.getByText(/^not enough data yet to show a trend$/i)).toBeVisible({
      timeout: 15_000,
    })
    // The figures stay, without a chart to read them from.
    await expect(page.getByText(/total sales/i)).toBeVisible()
    await expect(page.getByText(/^this period$/i)).toHaveCount(0)
    // With no previous period to compare against, no growth badge is shown.
    await expect(page.getByText(/^new$/i)).toHaveCount(0)
  })

  // A store selling in several currencies sums each one separately — the
  // figures are never converted — so the screen has to say which one it is
  // showing and let the merchant change it.
  test('scopes the figures to a currency the store sells in', async ({ page }) => {
    const creds = await login(page)
    await page.goto(HOME_PATH(creds.store_id))

    const totalSales = page.getByRole('button', { name: /total sales/i })
    await expect(totalSales).toContainText('$', { timeout: 15_000 })

    await page.locator('#home-currency').click()
    await page.getByRole('option', { name: /EUR/ }).click()

    await expect(totalSales).toContainText('€', { timeout: 15_000 })
    await expect(totalSales).not.toContainText('$')
  })

  test('lists what needs doing, and the rankings', async ({ page }) => {
    const creds = await login(page)
    // A counter at zero is not listed, so give the card something to show.
    await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    await page.goto(HOME_PATH(creds.store_id))

    await expect(page.getByRole('heading', { name: /^home$/i })).toBeVisible({
      timeout: 15_000,
    })

    await expect(page.getByText(/^[1-9]\d* orders? to fulfill$/i)).toBeVisible()
    await expect(page.getByText(/^0 /)).toHaveCount(0)

    // Rankings card with customer/category tabs
    await expect(page.getByText('Rankings', { exact: true })).toBeVisible()
    await page.getByRole('tab', { name: /^categories$/i }).click()
    await page.getByRole('tab', { name: /^customers$/i }).click()
  })

  test('says when everything is done', async ({ page }) => {
    const creds = await login(page)
    await page.route('**/api/v3/admin/dashboard/**', async (route) => {
      const response = await route.fetch()
      const body = await response.json()
      if (!Array.isArray(body.counters)) return route.fulfill({ response })
      body.counters = body.counters.map((counter: object) => ({ ...counter, value: 0 }))
      await route.fulfill({ response, json: body })
    })
    await page.goto(HOME_PATH(creds.store_id))

    await expect(page.getByText(/all caught up/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/to fulfill/i)).toHaveCount(0)
  })

  test('scopes metrics by channel via the switcher', async ({ page }) => {
    const creds = await login(page)
    await page.goto(HOME_PATH(creds.store_id))

    // Defaults to all channels
    const switcher = page.getByRole('combobox').filter({ hasText: /all channels/i })
    await expect(switcher).toBeVisible({ timeout: 15_000 })

    await switcher.click()
    await page.getByRole('option', { name: /wholesale/i }).click()

    await expect(page.getByRole('combobox').filter({ hasText: /wholesale/i })).toBeVisible()
    await expect(page.getByRole('button', { name: /total sales/i })).toBeVisible()
    // The channel may have nothing to act on, which lists no rows.
    await expect(page.getByText('To do', { exact: true })).toBeVisible()
  })

  test('orders to fulfill links to the filtered orders list', async ({ page }) => {
    const creds = await login(page)
    // A counter at zero is not a link, so make sure there is an order to fulfill.
    await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    await page.goto(HOME_PATH(creds.store_id))

    await page.getByRole('link', { name: /orders? to fulfill/i }).click()

    await expect(page).toHaveURL(/\/orders\?/, { timeout: 15_000 })
    await expect(page.getByText(/fulfillment/i).first()).toBeVisible()
  })
})
