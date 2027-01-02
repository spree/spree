import { expect, type Page, test } from '@playwright/test'
import { login, narrowQuickFilter, searchList } from './helpers'

const INTEGRATIONS_PATH = (storeId: string) => `/${storeId}/settings/integrations`

// The test app installs no integration that records its calls, so two
// connected integrations are answered here: one whose type keeps a call log
// and one whose type does not.
const LOGGED = { id: 'int_e2elogged', type: 'e2e_logged', name: 'E2E Logged' }
const UNLOGGED = { id: 'int_e2eunlogged', type: 'e2e_unlogged', name: 'E2E Unlogged' }

const LOGS = [
  {
    id: 'intlog_timeout',
    operation: 'resolve_address',
    status: null,
    error: 'Faraday::TimeoutError',
    duration_ms: 5003,
    request: { line1: '1 Main St', postalCode: '10001' },
    response: null,
    created_at: new Date(Date.now() - 60_000).toISOString(),
  },
  {
    id: 'intlog_ok',
    operation: 'create_transaction',
    status: 201,
    error: null,
    duration_ms: 182,
    request: { code: 'R123456789', type: 'SalesInvoice' },
    response: { totalTax: 8.88 },
    created_at: new Date(Date.now() - 3_600_000).toISOString(),
  },
]

const isFailed = (log: (typeof LOGS)[number]) => log.status === null || log.status >= 400

function integrationType(entry: typeof LOGGED, callLog: boolean) {
  return {
    type: entry.type,
    name: entry.name,
    group: null,
    description: null,
    logo_url: null,
    docs_url: null,
    call_log: callLog,
    schema: { type: 'object', properties: {} },
  }
}

function integration(entry: typeof LOGGED, callLog: boolean) {
  const now = new Date().toISOString()
  return {
    ...entry,
    group: null,
    active: true,
    preferences: {},
    call_log_count: callLog ? LOGS.length : null,
    failed_call_log_count: callLog ? LOGS.filter(isFailed).length : null,
    created_at: now,
    updated_at: now,
  }
}

async function answerIntegrations(page: Page) {
  await page.route('**/api/v3/admin/integrations/types', async (route) => {
    const body = await (await route.fetch()).json()
    body.data.push(integrationType(LOGGED, true), integrationType(UNLOGGED, false))
    await route.fulfill({ json: body })
  })
  await page.route('**/api/v3/admin/integrations?*', async (route) => {
    const body = await (await route.fetch()).json()
    body.data.push(integration(LOGGED, true), integration(UNLOGGED, false))
    await route.fulfill({ json: body })
  })
  await page.route(`**/api/v3/admin/integrations/${LOGGED.id}`, (route) =>
    route.fulfill({ json: integration(LOGGED, true) }),
  )
  await page.route(`**/api/v3/admin/integrations/${LOGGED.id}/logs/*`, async (route) => {
    const id = new URL(route.request().url()).pathname.split('/').pop()
    const log = LOGS.find((entry) => entry.id === id)
    await (log ? route.fulfill({ json: log }) : route.fulfill({ status: 404, json: {} }))
  })
  await page.route(`**/api/v3/admin/integrations/${LOGGED.id}/logs?*`, async (route) => {
    const params = new URL(route.request().url()).searchParams
    // The Status control sends the sides it keeps as a list.
    const sides = params.getAll('q[failed][]')
    const operation = params.get('q[operation_cont]') ?? ''
    const data = LOGS.filter(
      (log) =>
        (sides.length === 0 || sides.includes(String(isFailed(log)))) &&
        log.operation.includes(operation),
    ).map(({ request: _request, response: _response, ...summary }) => summary)
    await route.fulfill({
      json: { data, meta: { page: 1, limit: 25, count: data.length, pages: 1 } },
    })
  })
}

async function openSheet(page: Page, name: string) {
  const card = page.locator('[data-slot="card"]').filter({ hasText: name })
  await card.getByRole('button', { name: /^configure$/i }).click({ timeout: 15_000 })
  return page.getByRole('dialog')
}

test.describe('integration call log', () => {
  test('previews the latest calls in the sheet and leads to the full log', async ({ page }) => {
    await answerIntegrations(page)
    const creds = await login(page)
    await page.goto(INTEGRATIONS_PATH(creds.store_id))

    const log = (await openSheet(page, LOGGED.name)).getByRole('region', { name: /^call log$/i })
    await expect(log).toBeVisible({ timeout: 15_000 })
    await expect(log.getByText('resolve_address')).toBeVisible()
    await expect(log.getByText('Faraday::TimeoutError')).toBeVisible()
    await expect(log.getByText('create_transaction')).toBeVisible()

    await log.getByRole('link', { name: /^view all calls$/i }).click()
    await expect(page).toHaveURL(new RegExp(`/settings/integrations/${LOGGED.id}/logs`))
    await expect(page.getByRole('heading', { name: /^e2e logged call log$/i })).toBeVisible()
  })

  test('opens a previewed call on the call log page', async ({ page }) => {
    await answerIntegrations(page)
    const creds = await login(page)
    await page.goto(INTEGRATIONS_PATH(creds.store_id))

    const log = (await openSheet(page, LOGGED.name)).getByRole('region', { name: /^call log$/i })
    await log.getByText('create_transaction').click({ timeout: 15_000 })

    await expect(page).toHaveURL(/log=intlog_ok/)
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText('"R123456789"')).toBeVisible({ timeout: 15_000 })
  })

  test('summarises, searches, filters and opens calls on the page', async ({ page }) => {
    await answerIntegrations(page)
    const creds = await login(page)
    await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}/${LOGGED.id}/logs`)

    await expect(page.getByText(/^calls$/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/^failure rate$/i)).toBeVisible()
    await expect(page.getByText('50%')).toBeVisible()

    const table = page.getByRole('table')
    await expect(table.getByText('resolve_address')).toBeVisible()
    await expect(table.getByText('create_transaction')).toBeVisible()

    await searchList(page, /search by operation/i, 'create')
    await expect(table.getByText('resolve_address')).toHaveCount(0)
    await expect(table.getByText('create_transaction')).toBeVisible()
    await searchList(page, /search by operation/i, '')

    // A failed call is the bad state, so its dot is red where a plain `true` would be green.
    await page.getByRole('button', { name: /^status/i }).click()
    await expect(
      page.getByRole('menuitemcheckbox', { name: /^failed$/i }).locator('.bg-danger'),
    ).toHaveCount(1)
    await expect(
      page.getByRole('menuitemcheckbox', { name: /^succeeded$/i }).locator('.bg-success'),
    ).toHaveCount(1)
    await page.keyboard.press('Escape')

    await narrowQuickFilter(page, /^status/i, /^failed$/i)
    await expect(table.getByText('create_transaction')).toHaveCount(0)
    await expect(table.getByText('resolve_address')).toBeVisible()

    await table.getByText('resolve_address').click()
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText('"10001"')).toBeVisible({ timeout: 15_000 })
    await expect(sheet.getByText('Faraday::TimeoutError')).toBeVisible()
  })

  test('offers a retry when a call or the preview cannot be loaded', async ({ page }) => {
    await answerIntegrations(page)
    const creds = await login(page)

    // A bookmarked call that has since been purged answers 404.
    await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}/${LOGGED.id}/logs?log=intlog_gone`)
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText(/couldn't load this call/i)).toBeVisible({ timeout: 15_000 })
    await expect(sheet.getByRole('button', { name: /retry|try again/i })).toBeVisible()

    await page.route(`**/api/v3/admin/integrations/${LOGGED.id}/logs?*limit=5*`, (route) =>
      route.fulfill({ status: 500, json: { error: { code: 'server_error', message: 'Boom' } } }),
    )
    await page.goto(INTEGRATIONS_PATH(creds.store_id))
    const log = (await openSheet(page, LOGGED.name)).getByRole('region', { name: /^call log$/i })
    await expect(log.getByText(/couldn't load the call log/i)).toBeVisible({ timeout: 15_000 })
    await expect(log.getByText(/no calls recorded/i)).toHaveCount(0)
  })

  test('says why a call opens without its request and response', async ({ page }) => {
    await answerIntegrations(page)
    // The API leaves the bodies out for a role without the permission they need.
    await page.route(`**/api/v3/admin/integrations/${LOGGED.id}/logs/intlog_ok`, (route) => {
      const { request: _request, response: _response, ...summary } = LOGS[1]
      return route.fulfill({ json: summary })
    })
    const creds = await login(page)
    await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}/${LOGGED.id}/logs?log=intlog_ok`)

    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText(/can't see this call's request and response/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(sheet.getByText('"R123456789"')).toHaveCount(0)
  })

  test('shows no call log for an integration that keeps none', async ({ page }) => {
    await answerIntegrations(page)
    const creds = await login(page)
    await page.goto(INTEGRATIONS_PATH(creds.store_id))

    const sheet = await openSheet(page, UNLOGGED.name)
    await expect(sheet.getByRole('heading', { name: UNLOGGED.name })).toBeVisible({
      timeout: 15_000,
    })
    await expect(sheet.getByRole('region', { name: /^call log$/i })).toHaveCount(0)
  })
})
