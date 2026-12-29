import { expect, type Page, test } from '@playwright/test'
import { adminRequest, type E2ELoginSession, login } from './helpers'

const GUIDE_PATH = (storeId: string) => `/${storeId}/settings/agentic-shopping`

// These storefronts answer in the test server only, see global-setup.ts.
const READY = 'https://ready.agents.example.com'
const NO_SERVER_SIDE_KEY = 'https://key.agents.example.com'
const OUTDATED = 'https://old.agents.example.com'

type Method = { id: string; agent_payments_enabled: boolean }

function step(page: Page, key: string) {
  return page.locator(`[data-step="${key}"]`)
}

function status(page: Page, key: string) {
  return step(page, key).locator('[data-slot="section-header"] [data-slot="status-badge"]')
}

async function openGuide(page: Page, creds: E2ELoginSession, key: string) {
  await page.goto(GUIDE_PATH(creds.store_id))
  await expect(step(page, key)).toBeVisible({ timeout: 15_000 })
}

async function setStorefrontUrl(page: Page, creds: E2ELoginSession, url: string | null) {
  await adminRequest(page, creds, 'patch', '/store', { storefront_url: url })
}

// Changes the one shared store's storefront URL, and puts it back afterwards.
test.describe.configure({ mode: 'serial' })

test.describe('agentic shopping', () => {
  let creds: E2ELoginSession
  let originalUrl: string | null

  test.beforeEach(async ({ page }) => {
    creds = await login(page)
    const store = await adminRequest<{ storefront_url: string | null }>(
      page,
      creds,
      'get',
      '/store',
    )
    originalUrl = store.storefront_url
  })

  test.afterEach(async ({ page }) => {
    await setStorefrontUrl(page, creds, originalUrl)
  })

  test('starts at the storefront and moves on once its URL is saved', async ({ page }) => {
    await setStorefrontUrl(page, creds, null)
    await page.goto(`/${creds.store_id}/settings/payment-methods`)
    await page
      .getByRole('link', { name: /^agentic shopping$/i })
      .first()
      .click()

    await expect(status(page, 'storefront')).toHaveText('Needs action', { timeout: 15_000 })
    await expect(step(page, 'storefront').getByText(/save your storefront url/i)).toBeVisible()

    try {
      await page.getByRole('button', { name: /^connect storefront$/i }).click()
      const sheet = page.getByRole('dialog')
      await sheet.getByLabel('Storefront URL').fill(READY)
      await sheet.getByRole('button', { name: /save/i }).click()
      // Saving also connects storefront sync, whose endpoint is removed below.
      await expect(sheet.getByLabel('Sync key')).toHaveValue(/^[0-9a-f]{64}$/, {
        timeout: 15_000,
      })
      await page.keyboard.press('Escape')

      await expect(status(page, 'storefront')).toHaveText('Done', { timeout: 15_000 })
      await expect(step(page, 'storefront').getByText(`${READY}/mcp`)).toBeVisible()
    } finally {
      const { data } = await adminRequest<{ data: { id: string }[] }>(
        page,
        creds,
        'get',
        '/webhook_endpoints?q[url_cont]=agents.example.com',
      )
      for (const endpoint of data) {
        await adminRequest(page, creds, 'delete', `/webhook_endpoints/${endpoint.id}`)
      }
    }
  })

  test('shows the address for agents, and checks the storefront again on request', async ({
    page,
  }) => {
    await setStorefrontUrl(page, creds, READY)
    await openGuide(page, creds, 'storefront')

    const address = step(page, 'storefront')
    await expect(address.getByText(`${READY}/mcp`)).toBeVisible()
    await expect(status(page, 'storefront')).toHaveText('Done')

    // The storefront changes under the page, which only a new check can see.
    await setStorefrontUrl(page, creds, OUTDATED)
    const checked = page.waitForResponse(
      (response) => response.url().includes('/agentic_shopping?') && response.ok(),
    )
    await address.getByRole('button', { name: /^check again$/i }).click()
    expect(new URL((await checked).url()).searchParams.get('refresh')).toBe('true')

    await expect(status(page, 'storefront')).toHaveText('Needs action')
    await expect(address.getByRole('link', { name: /update it to the latest/i })).toHaveAttribute(
      'href',
      /6\.1-to-6\.2/,
    )
  })

  test('sends the merchant to API keys when the storefront key is not server-side', async ({
    page,
  }) => {
    await setStorefrontUrl(page, creds, NO_SERVER_SIDE_KEY)
    await openGuide(page, creds, 'storefront')

    await expect(step(page, 'storefront').getByText(/api key is not server-side/i)).toBeVisible()
    await step(page, 'storefront')
      .getByRole('link', { name: /go to api keys/i })
      .click()
    await expect(page).toHaveURL(/\/settings\/api-keys/)
  })

  test('links to Product feeds from the storefront step', async ({ page }) => {
    await openGuide(page, creds, 'storefront')

    await step(page, 'storefront')
      .getByRole('link', { name: /^go to product feeds$/i })
      .click()
    await expect(page).toHaveURL(/\/settings\/product-feeds/)
  })

  test('explains how to try it, and links to AI Agents, which links back', async ({ page }) => {
    await setStorefrontUrl(page, creds, READY)
    await openGuide(page, creds, 'try_it')

    await expect(
      step(page, 'try_it').getByRole('button', { name: /^copy address$/i }),
    ).toBeVisible()
    await expect(
      step(page, 'try_it').getByText(`What does ${creds.store_name} sell`, { exact: false }),
    ).toBeVisible()

    await page.getByRole('link', { name: /^go to ai agents$/i }).click()
    await expect(page).toHaveURL(/\/settings\/ai-agents/)
    await page.getByRole('link', { name: /^go to agentic shopping$/i }).click()
    await expect(page).toHaveURL(/\/settings\/agentic-shopping/)
  })
})

test('writes a blank policy without leaving the page', async ({ page }) => {
  const creds = await login(page)
  const name = `Gift policy ${Date.now()}`
  const policy = await adminRequest<{ id: string }>(page, creds, 'post', '/policies', { name })
  try {
    await openGuide(page, creds, 'shopper_information')
    const row = page.locator(`[data-information="${name}"]`)
    await expect(row.getByText(/write it in plain words/i)).toBeVisible()
    await row.getByRole('button', { name: `Write: ${name}` }).click()

    const sheet = page.getByRole('dialog')
    await expect(sheet.getByLabel('Name')).toHaveValue(name)
    await expect(sheet.getByText(/write it in plain words/i)).toBeVisible()
    await sheet.locator('[contenteditable="true"]').fill('Gifts can be returned for 60 days.')
    await sheet.getByRole('button', { name: /^save$/i }).click()

    await expect(sheet).toBeHidden()
    await expect(row.getByText('Assistants can answer questions from it.')).toBeVisible()
    await expect(row.getByRole('button', { name: `Edit: ${name}` })).toBeVisible()
  } finally {
    await adminRequest(page, creds, 'delete', `/policies/${policy.id}`)
  }
})

// `E2E Gateway` stands in for a payment provider that takes agent payments, see
// global-setup.ts. Its key decides what it still needs.
test.describe('payment in agents', () => {
  const suffix = Date.now()

  async function withMethods(
    page: Page,
    methods: { type: string; name: string; preferences?: object }[],
    run: (creds: E2ELoginSession, ids: string[]) => Promise<void>,
  ) {
    const creds = await login(page)
    const ids: string[] = []
    try {
      for (const method of methods) {
        const { id } = await adminRequest<Method>(page, creds, 'post', '/payment_methods', {
          active: true,
          storefront_visible: true,
          ...method,
        })
        ids.push(id)
      }
      await openGuide(page, creds, 'payment')
      await run(creds, ids)
    } finally {
      for (const id of ids) await adminRequest(page, creds, 'delete', `/payment_methods/${id}`)
    }
  }

  const row = (page: Page, name: string) =>
    step(page, 'payment').locator(`[data-payment-method="${name}"]`)

  test('holds the switch back until the provider has what it needs', async ({ page }) => {
    const card = `Agent card ${suffix}`
    const cheque = `Agent cheque ${suffix}`

    await withMethods(
      page,
      [
        { type: 'e2e_gateway', name: card, preferences: { dummy_key: 'new' } },
        { type: 'check', name: cheque },
      ],
      async (creds, [cardId]) => {
        await expect(
          step(page, 'payment').getByText(
            new RegExp(`paid on your checkout only: .*${cheque}`, 'i'),
          ),
        ).toBeVisible()
        await expect(row(page, cheque)).toHaveCount(0)

        // A code the dashboard has no words for shows the provider's own.
        await expect(row(page, card).getByText('Needs action')).toBeVisible()
        await expect(row(page, card).getByText('Create an E2E profile')).toBeVisible()
        await expect(row(page, card).getByRole('switch')).toBeDisabled()

        await row(page, card)
          .getByRole('button', { name: `Set up: ${card}` })
          .click()
        const sheet = page.getByRole('dialog')
        await expect(
          sheet.getByRole('link', { name: 'Open: Create an E2E profile' }),
        ).toHaveAttribute('href', 'https://gateway.example.com/profile')
        await expect(sheet.getByText('Connect agents at E2E Gateway')).toBeVisible()
        await expect(sheet.getByRole('link', { name: 'Edit payment method' })).toHaveAttribute(
          'href',
          new RegExp(`/settings/payment-methods\\?edit=.*${cardId}`),
        )

        await adminRequest(page, creds, 'patch', `/payment_methods/${cardId}`, {
          preferences: { dummy_key: 'agent-ready' },
        })
        await openGuide(page, creds, 'payment')
        await row(page, card).getByRole('switch').click()

        await expect(row(page, card).getByText('Active', { exact: true })).toBeVisible()
        const saved = await adminRequest<Method>(page, creds, 'get', `/payment_methods/${cardId}`)
        expect(saved.agent_payments_enabled).toBe(true)
      },
    )
  })

  test('runs a test payment and shows what the provider answered', async ({ page }) => {
    const passes = `Agent pass ${suffix}`
    const declines = `Agent decline ${suffix}`
    const unsupported = `Agent bogus ${suffix}`

    await withMethods(
      page,
      [
        { type: 'e2e_gateway', name: passes, preferences: { dummy_key: 'agent-ready' } },
        { type: 'e2e_gateway', name: declines, preferences: { dummy_key: 'agent-declined' } },
        { type: 'bogus', name: unsupported },
      ],
      async () => {
        for (const [name, answer] of [
          [passes, /the test payment succeeded/i],
          [declines, /the test payment failed: E2E card declined/i],
          [
            unsupported,
            /cannot run a test payment\. If its provider has a test mode, switch to it and try again\./i,
          ],
        ] as const) {
          await row(page, name)
            .getByRole('button', { name: `Set up: ${name}` })
            .click()
          const sheet = page.getByRole('dialog')
          await sheet.getByRole('button', { name: /^run a test payment$/i }).click()
          await expect(sheet.getByRole('status')).toHaveText(answer)
          await sheet.getByRole('button', { name: /^done$/i }).click()
          await expect(sheet).toBeHidden()
        }
      },
    )
  })
})
