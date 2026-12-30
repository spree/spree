import { expect, test } from '@playwright/test'
import { login } from './helpers'

test.describe('session renewal', () => {
  // A refusal for too many requests says nothing about who is signed in, so
  // it must neither leave the page blank nor ask for the password again.
  test('offers another try when the session cannot be checked', async ({ page }) => {
    const creds = await login(page)
    await page.route('**/api/v3/admin/auth/refresh', (route) =>
      route.fulfill({
        status: 429,
        headers: { 'Retry-After': '1' },
        json: { error: { code: 'rate_limit_exceeded', message: 'Too many requests.' } },
      }),
    )
    await page.goto(`/${creds.store_id}/products`)

    await expect(page.getByText('Too many requests.')).toBeVisible({ timeout: 20_000 })

    await page.unroute('**/api/v3/admin/auth/refresh')
    await page.getByRole('button', { name: /try again/i }).click()

    await expect(page.getByRole('heading', { name: /^products$/i })).toBeVisible({
      timeout: 15_000,
    })
  })
})
