import { expect, type Page, test } from '@playwright/test'
import { gotoIndex, login } from './helpers'

const TAXES_PATH = (storeId: string) => `/${storeId}/settings/taxes`
const MARKETS_PATH = (storeId: string) => `/${storeId}/settings/markets`

// The test app installs no tax service (Avalara needs real credentials), so
// one is answered here: E2E Tax is an installed tax integration whose engine
// handles everything Spree's own rates cannot, and becomes available once the
// store connects it.
async function stubTaxService(page: Page) {
  const state = { connected: false, connectAttempts: 0 }
  const isPath = (suffix: string) => (url: URL) => url.pathname.endsWith(`/api/v3/admin${suffix}`)

  await page.route(isPath('/integrations/types'), async (route) => {
    const body = await (await route.fetch()).json()
    body.data.push({
      type: 'e2e_tax',
      name: 'E2E Tax',
      group: 'tax',
      description: 'Calculates tax through the E2E Tax service.',
      logo_url: null,
      docs_url: null,
      call_log: false,
      schema: {
        type: 'object',
        properties: { api_key: { type: 'string', title: 'API key' } },
      },
    })
    await route.fulfill({ json: body })
  })

  await page.route(isPath('/integrations'), async (route) => {
    const request = route.request()
    if (request.method() === 'POST') {
      if (request.postDataJSON()?.type !== 'e2e_tax') return route.continue()

      state.connectAttempts += 1
      state.connected = true
      return route.fulfill({ status: 201, json: integrationRecord() })
    }

    const body = await (await route.fetch()).json()
    if (state.connected) body.data.push(integrationRecord())
    await route.fulfill({ json: body })
  })

  await page.route(isPath('/tax_providers'), async (route) => {
    const body = await (await route.fetch()).json()
    body.data.push({
      ...body.data[0],
      id: 'e2e_tax',
      name: 'E2E Tax',
      default: false,
      available: state.connected,
      unsupported_capabilities: [],
      setup_issues: [],
    })
    await route.fulfill({ json: body })
  })

  return state
}

function integrationRecord() {
  return { id: 'int_e2e_tax', type: 'e2e_tax', name: 'E2E Tax', active: true, preferences: {} }
}

function connectSheet(page: Page) {
  return page
    .getByRole('dialog')
    .filter({ has: page.getByRole('heading', { name: 'E2E Tax', exact: true }) })
}

test.describe('tax integrations', () => {
  test('offers an installed tax service on the Taxes page and connects it', async ({ page }) => {
    const service = await stubTaxService(page)
    const creds = await login(page)
    await page.goto(TAXES_PATH(creds.store_id))

    const promo = page.getByText(/^calculate tax automatically with e2e tax$/i)
    await expect(promo).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText('Calculates tax through the E2E Tax service.')).toBeVisible()

    // Cancel connects nothing.
    await page.getByRole('button', { name: /^connect$/i }).click()
    const sheet = connectSheet(page)
    await expect(sheet).toBeVisible()
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet).toHaveCount(0)
    expect(service.connectAttempts).toBe(0)
    await expect(promo).toBeVisible()

    await page.getByRole('button', { name: /^connect$/i }).click()
    await sheet.locator('#preference-api_key').fill('e2e-key')
    await sheet.getByRole('button', { name: /^connect$/i }).click()
    await expect(sheet).toHaveCount(0, { timeout: 15_000 })

    // Connected, but no market uses it yet: the page now points at Markets.
    await expect(promo).toHaveCount(0)
    await expect(page.getByText(/^e2e tax is connected$/i)).toBeVisible()
  })

  test("connects a tax service from a market's tax engine and selects it", async ({ page }) => {
    const service = await stubTaxService(page)
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), /add market/i)

    await page.getByRole('button', { name: /add market/i }).click()
    await expect(page.getByRole('heading', { name: /add market/i })).toBeVisible()

    // A new market runs on the installation default, Spree's own rates.
    const engine = page.locator('#market-tax-provider')
    const defaultEngine = /^default \(spree tax rates\)$/i
    await expect(engine).toHaveText(defaultEngine, { timeout: 15_000 })
    await expect(page.getByText(/^e2e tax handles all of these\.$/i)).toBeVisible()

    // Cancel leaves the market's engine as it was.
    await page.getByRole('button', { name: /^connect e2e tax$/i }).click()
    const sheet = connectSheet(page)
    await expect(sheet).toBeVisible()
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet).toHaveCount(0)
    expect(service.connectAttempts).toBe(0)
    await expect(engine).toHaveText(defaultEngine)

    // A successful connection selects the service for this market.
    await page.getByRole('button', { name: /^connect e2e tax$/i }).click()
    await sheet.locator('#preference-api_key').fill('e2e-key')
    await sheet.getByRole('button', { name: /^connect$/i }).click()
    await expect(sheet).toHaveCount(0, { timeout: 15_000 })
    await expect(engine).toHaveText(/^e2e tax$/i, { timeout: 15_000 })
    await expect(page.getByText(/handles all of these/i)).toHaveCount(0)
  })

  test('switches a market to a tax service that is already connected', async ({ page }) => {
    const service = await stubTaxService(page)
    service.connected = true
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), /add market/i)

    await page.getByRole('button', { name: /add market/i }).click()
    await expect(page.getByRole('heading', { name: /add market/i })).toBeVisible()

    await page.getByRole('button', { name: /^use e2e tax$/i }).click()
    await expect(page.locator('#market-tax-provider')).toHaveText(/^e2e tax$/i)
  })
})
