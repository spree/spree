import { expect, test } from '@playwright/test'
import { deleteSeededRecords, login, seedRecord } from './helpers'

test.describe('csv export', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  // The done email's link, for an export nobody waited for in the browser,
  // such as one an agent asked for over MCP.
  test('the link in the export email downloads the file', async ({ page }) => {
    test.setTimeout(120_000)

    const session = await login(page)
    const record = await seedRecord(page, session, '/exports', {
      type: 'products',
      record_selection: 'all',
    })

    // The home page is where an export without a page of its own links to.
    for (const path of ['', '/products']) {
      const download = page.waitForEvent('download', { timeout: 60_000 })
      await page.goto(`/${session.store_id}${path}?export=${record.id}`)

      expect((await download).suggestedFilename()).toMatch(/^products-.*\.csv$/)
      await expect(page.getByText('Export downloaded')).toBeVisible()
      await expect(page).not.toHaveURL(/export=/)
    }

    // Signed out, as someone who only works through an agent would be.
    await page.context().clearCookies()
    await page.goto(`/${session.store_id}?export=${record.id}`)
    await page.getByLabel(/email/i).fill(session.admin_email)
    await page.getByLabel(/password/i).fill(session.admin_password)
    const afterSignIn = page.waitForEvent('download', { timeout: 60_000 })
    await page.getByRole('button', { name: /^sign in$/i }).click()
    expect((await afterSignIn).suggestedFilename()).toMatch(/^products-.*\.csv$/)
  })
})
