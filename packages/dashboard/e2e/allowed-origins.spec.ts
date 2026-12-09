import { expect, type Page, test } from '@playwright/test'
import {
  addTeammate,
  adminRequest,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  TEAMMATE_PASSWORD,
} from './helpers'

const ALLOWED_ORIGINS_PATH = (storeId: string) => `/${storeId}/settings/allowed-origins`
const CTA = /add allowed origin/i

async function createAllowedOrigin(page: Page, origin: string) {
  await page.getByRole('button', { name: /add allowed origin/i }).click()
  await expect(page.getByRole('heading', { name: /add allowed origin/i })).toBeVisible()

  await page.locator('#origin').fill(origin)

  await page.getByRole('button', { name: /add origin/i }).click()
}

test.describe('allowed origins', () => {
  test('lists allowed origins', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, ALLOWED_ORIGINS_PATH(creds.store_id), CTA)
  })

  test('creates a new allowed origin', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, ALLOWED_ORIGINS_PATH(creds.store_id), CTA)

    const origin = `https://e2e-${Date.now()}.example.com`

    await createAllowedOrigin(page, origin)

    await expect(rowButton(page, origin)).toBeVisible({ timeout: 15_000 })
  })

  test('shows inline validation for a malformed origin', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, ALLOWED_ORIGINS_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: /add allowed origin/i }).click()
    await expect(page.getByRole('heading', { name: /add allowed origin/i })).toBeVisible()

    await page.locator('#origin').fill('not a url')
    await page.getByRole('button', { name: /add origin/i }).click()

    await expect(page.getByText(/must be a bare origin/i)).toBeVisible()
  })

  test('edits an allowed origin', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, ALLOWED_ORIGINS_PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const original = `https://edit-${suffix}.example.com`
    const updated = `https://edit-${suffix}.example.net`

    await createAllowedOrigin(page, original)
    await expect(rowButton(page, original)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, original).click()
    await expect(page.getByRole('heading', { name: original })).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('#origin')).toHaveValue(original)

    await page.locator('#origin').fill(updated)
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(rowButton(page, updated)).toBeVisible({ timeout: 15_000 })
  })

  test('deletes an allowed origin', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, ALLOWED_ORIGINS_PATH(creds.store_id), CTA)

    const origin = `https://del-${Date.now()}.example.com`

    await createAllowedOrigin(page, origin)
    await expect(rowButton(page, origin)).toBeVisible({ timeout: 15_000 })

    await openRowMenu(page, origin)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /remove allowed origin\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, origin)).toHaveCount(0, { timeout: 15_000 })
  })

  // A page on an allowed origin can sign in as any staff member who opens
  // it, so a teammate who manages API keys can remove an origin but not add
  // or change one.
  test('lets a teammate who manages API keys only remove origins', async ({ page, browser }) => {
    const session = await login(page)
    const stamp = Date.now()
    const email = `e2e-api-keys-only-${stamp}@example.com`
    const origin = `https://teammate-${stamp}.example.com`
    await adminRequest(page, session, 'post', '/allowed_origins', { origin })
    const role = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-api-keys-only-${stamp}`,
      permissions: ['write_api_keys'],
    })
    await addTeammate(page, session, email, role.id)

    const context = await browser.newContext({ baseURL: new URL(page.url()).origin })
    try {
      const teammate = await context.newPage()
      await login(teammate, { email, password: TEAMMATE_PASSWORD })
      await teammate.goto(ALLOWED_ORIGINS_PATH(session.store_id))

      await expect(rowButton(teammate, origin)).toBeVisible({ timeout: 15_000 })
      await expect(teammate.getByRole('button', { name: CTA })).toHaveCount(0)

      await openRowMenu(teammate, origin)
      await expect(teammate.getByRole('menuitem', { name: /^edit$/i })).toHaveCount(0)
      await expect(teammate.getByRole('menuitem', { name: /^delete$/i })).toBeVisible()
    } finally {
      await context.close()
    }
  })
})
