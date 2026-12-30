import { expect, test } from '@playwright/test'
import { sellerLogin } from './helpers'

test.describe('seller panel — error screen', () => {
  test('a page that fails to render shows the error screen inside the panel', async ({ page }) => {
    // A product count that is an object instead of a number makes the home
    // page throw while rendering.
    await page.route(/\/api\/v3\/seller\/products\?.*limit=1/, async (route) => {
      if (route.request().method() !== 'GET') return route.fallback()
      const response = await route.fetch()
      const body = await response.json()
      await route.fulfill({
        response,
        json: { ...body, meta: { ...body.meta, count: { broken: true } } },
      })
    })

    await sellerLogin(page)

    await expect(page.getByText('Something went wrong')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: 'Try again' })).toBeVisible()
    // Only the page failed: the panel's navigation still works.
    await page.unrouteAll({ behavior: 'ignoreErrors' })
    await page
      .getByRole('link', { name: /^products$/i })
      .first()
      .click()
    await expect(page).toHaveURL(/\/products/)
    await expect(page.getByText('Something went wrong')).toHaveCount(0)
  })

  test('Try again fetches the page again and recovers', async ({ page }) => {
    let broken = true
    await page.route(/\/api\/v3\/seller\/products\?.*limit=1/, async (route) => {
      if (route.request().method() !== 'GET' || !broken) return route.fallback()
      const response = await route.fetch()
      const body = await response.json()
      await route.fulfill({
        response,
        json: { ...body, meta: { ...body.meta, count: { broken: true } } },
      })
    })

    await sellerLogin(page)
    await expect(page.getByText('Something went wrong')).toBeVisible({ timeout: 15_000 })

    broken = false
    await page.getByRole('button', { name: 'Try again' }).click()

    await expect(page.getByRole('heading', { name: /^Hello, / })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText('Something went wrong')).toHaveCount(0)
  })
})
