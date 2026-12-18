import { expect, test } from '@playwright/test'
import { adminRequest, gotoIndex, login } from './helpers'

const WEBHOOKS_PATH = (storeId: string) => `/${storeId}/settings/webhooks`
const STOREFRONT_PATH = (storeId: string) => `/${storeId}/settings/storefront`

// Changes the one shared store's storefront URL, and puts it back afterwards.
test.describe.configure({ mode: 'serial' })

test.describe('storefront webhook', () => {
  test('connects the storefront webhook, shows its secret once, and follows a storefront move', async ({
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

    try {
      await adminRequest(page, creds, 'patch', '/store', { storefront_url: firstUrl })

      await gotoIndex(page, WEBHOOKS_PATH(creds.store_id), /new endpoint/i)
      await expect(page.getByText(/keep your storefront in sync/i)).toBeVisible({
        timeout: 15_000,
      })
      await page.getByRole('button', { name: /^connect$/i }).click()

      const dialog = page.getByRole('dialog')
      await expect(
        dialog.getByRole('heading', { name: /set the secret in your storefront/i }),
      ).toBeVisible({ timeout: 15_000 })
      await expect(dialog.getByLabel('SPREE_WEBHOOK_SECRET')).toHaveValue(/^[0-9a-f]{64}$/)
      await expect(dialog.getByRole('button', { name: /send test event/i })).toBeVisible()
      await dialog.getByRole('button', { name: /^done$/i }).click()

      // Connected: the prompt leaves, and the endpoint is a row like any other.
      await expect(page.getByText(/keep your storefront in sync/i)).toHaveCount(0)
      await expect(page.getByText(`${firstUrl}/api/webhooks/spree`)).toBeVisible()

      // The storefront moves: its settings page offers to move the endpoint too.
      await adminRequest(page, creds, 'patch', '/store', { storefront_url: movedUrl })
      await page.goto(STOREFRONT_PATH(creds.store_id))
      await expect(page.getByText(/your storefront moved/i)).toBeVisible({ timeout: 15_000 })
      await page.getByRole('button', { name: /^update url$/i }).click()

      await expect(page.getByText(/^storefront sync/i)).toBeVisible({ timeout: 15_000 })
      await expect(page.getByRole('link', { name: `${movedUrl}/api/webhooks/spree` })).toBeVisible()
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
