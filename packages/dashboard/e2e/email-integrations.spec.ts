import { expect, type Page, test } from '@playwright/test'
import { login } from './helpers'

const EMAILS_PATH = (storeId: string) => `/${storeId}/settings/emails`
const isPath = (suffix: string) => (url: URL) => url.pathname.endsWith(`/api/v3/admin${suffix}`)

const KLAVIYO_TYPE = {
  type: 'klaviyo',
  name: 'Klaviyo',
  group: 'marketing',
  description: 'Customer profiles, newsletter sign-ups and order events in Klaviyo.',
  logo_url: null,
  docs_url: null,
  call_log: false,
  schema: {
    type: 'object',
    properties: { klaviyo_private_api_key: { type: 'string', title: 'Private API key' } },
  },
}

// Whether Klaviyo is installed depends on the host's gems, so each test
// answers it: `installed` lists it among the integration types, `active`
// adds the store's switched-on connection.
async function stubKlaviyo(
  page: Page,
  { installed, active }: { installed: boolean; active?: boolean },
) {
  await page.route(isPath('/integrations/types'), async (route) => {
    const body = await (await route.fetch()).json()
    body.data = body.data.filter((type: { type: string }) => type.type !== 'klaviyo')
    if (installed) body.data.push(KLAVIYO_TYPE)
    await route.fulfill({ json: body })
  })

  await page.route(isPath('/integrations'), async (route) => {
    if (route.request().method() !== 'GET') return route.continue()

    const body = await (await route.fetch()).json()
    body.data = body.data.filter((record: { type: string }) => record.type !== 'klaviyo')
    if (active) {
      body.data.push({
        id: 'int_e2eklaviyo',
        type: 'klaviyo',
        name: 'Klaviyo',
        active: true,
        preferences: {},
        created_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      })
    }
    await route.fulfill({ json: body })
  })
}

// Waits for both lists the promo reads, so an absent promo is a decision and
// not one still loading.
async function gotoWithIntegrations(page: Page, path: string) {
  const loaded = (suffix: string) =>
    page.waitForResponse((res) => isPath(suffix)(new URL(res.url())) && res.ok(), {
      timeout: 15_000,
    })
  const lists = Promise.all([loaded('/integrations/types'), loaded('/integrations')])
  await page.goto(path)
  await lists
  await page.evaluate(
    () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
  )
}

const promoTitle = (page: Page) => page.getByText('Send customer emails with Klaviyo')

test.describe('email integrations', () => {
  test('offers to connect Klaviyo when it is installed', async ({ page }) => {
    const creds = await login(page)
    await stubKlaviyo(page, { installed: true })
    await page.goto(EMAILS_PATH(creds.store_id))

    await expect(promoTitle(page)).toBeVisible({ timeout: 15_000 })
    // The promo sits inside the settings form: Connect must not save it.
    const storeSaves: string[] = []
    page.on('request', (request) => {
      if (request.method() === 'PATCH' && isPath('/store')(new URL(request.url()))) {
        storeSaves.push(request.url())
      }
    })
    await page.locator('#store-mail-from-address').fill('unsaved@example.com')
    await page.getByRole('button', { name: /^connect$/i }).click()

    const sheet = page.getByRole('dialog')
    await expect(sheet.getByRole('heading', { name: 'Klaviyo' })).toBeVisible({ timeout: 15_000 })
    await expect(sheet.locator('#preference-klaviyo_private_api_key')).toBeVisible()
    expect(storeSaves).toEqual([])
    await expect(page.locator('#store-mail-from-address')).toHaveValue('unsaved@example.com')
  })

  test('says nothing about Klaviyo when it is not installed', async ({ page }) => {
    const creds = await login(page)
    await stubKlaviyo(page, { installed: false })
    await gotoWithIntegrations(page, EMAILS_PATH(creds.store_id))

    await expect(page.getByRole('heading', { name: /^email settings$/i })).toBeVisible()
    await expect(promoTitle(page)).toHaveCount(0)
  })

  test('stops offering Klaviyo once the store has switched it on', async ({ page }) => {
    const creds = await login(page)
    await stubKlaviyo(page, { installed: true, active: true })
    await gotoWithIntegrations(page, EMAILS_PATH(creds.store_id))

    await expect(page.getByRole('heading', { name: /^email settings$/i })).toBeVisible()
    await expect(promoTitle(page)).toHaveCount(0)
  })
})
