import { expect, test } from '@playwright/test'
import { adminRequest, login } from './helpers'

const STOREFRONT_PATH = (storeId: string) => `/${storeId}/settings/storefront`

// Changes the one shared store's storefront URL, and puts it back afterwards.
test.describe.configure({ mode: 'serial' })

test.describe('storefront sync', () => {
  test('turns on when the storefront URL is saved, shows its key once, and follows a move', async ({
    page,
  }) => {
    const creds = await login(page)
    const original = await adminRequest<{ storefront_url: string | null }>(
      page,
      creds,
      'get',
      '/store',
    )
    const suffix = Date.now()
    const firstUrl = `https://shop-${suffix}.example.com`
    const movedUrl = `https://new-shop-${suffix}.example.com`

    async function saveStorefrontUrl(url: string) {
      await page
        .getByRole('button', { name: /^(change|connect)$/i })
        .first()
        .click()
      const sheet = page.getByRole('dialog')
      await sheet.getByLabel('Storefront URL').fill(url)
      await sheet.getByRole('button', { name: /save/i }).click()
      return sheet
    }

    try {
      await adminRequest(page, creds, 'patch', '/store', { storefront_url: null })
      await page.goto(STOREFRONT_PATH(creds.store_id))

      // Saving the URL turns sync on and keeps the sheet open on its new key.
      const sheet = await saveStorefrontUrl(firstUrl)
      await expect(sheet.getByText(/^storefront sync/i)).toBeVisible({ timeout: 15_000 })
      await expect(sheet.getByLabel('Sync key')).toHaveValue(/^[0-9a-f]{64}$/)
      const key = await sheet.getByLabel('Sync key').inputValue()
      // The example storefront doesn't exist, so the check fails in plain words.
      await expect(sheet.getByText(/couldn't reach your storefront/i)).toBeVisible({
        timeout: 30_000,
      })
      await page.keyboard.press('Escape')

      const { data: created } = await adminRequest<{ data: { url: string }[] }>(
        page,
        creds,
        'get',
        `/webhook_endpoints?q[url_cont]=${suffix}`,
      )
      expect(created.map((endpoint) => endpoint.url)).toEqual([`${firstUrl}/api/webhooks/spree`])

      // Moving the storefront moves sync with it and keeps its key, so the
      // sheet closes, and the key stays on the page until the storefront answers.
      await saveStorefrontUrl(movedUrl)
      await expect(page.getByRole('dialog')).toHaveCount(0, { timeout: 15_000 })
      await expect(page.getByText(/^storefront sync/i)).toBeVisible()
      await expect(page.getByLabel('Sync key')).toHaveValue(key)

      const { data: moved } = await adminRequest<{ data: { url: string }[] }>(
        page,
        creds,
        'get',
        `/webhook_endpoints?q[url_cont]=${suffix}`,
      )
      expect(moved.map((endpoint) => endpoint.url)).toEqual([`${movedUrl}/api/webhooks/spree`])
    } finally {
      const { data } = await adminRequest<{ data: { id: string }[] }>(
        page,
        creds,
        'get',
        `/webhook_endpoints?q[url_cont]=${suffix}`,
      )
      for (const endpoint of data) {
        await adminRequest(page, creds, 'delete', `/webhook_endpoints/${endpoint.id}`)
      }
      await adminRequest(page, creds, 'patch', '/store', {
        storefront_url: original.storefront_url,
      })
    }
  })
})
