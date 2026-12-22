import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  type E2ELoginSession,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  section,
} from './helpers'

const FEEDS_PATH = (storeId: string) => `/${storeId}/settings/product-feeds`
const CTA = /^new feed$/i
const STOREFRONT_URL = 'https://feeds.example.com'

async function setStorefrontUrl(page: Page, creds: E2ELoginSession, url: string | null) {
  await adminRequest(page, creds, 'patch', '/store', { storefront_url: url })
}

async function createFeed(page: Page, name: string, slug: string) {
  await page.getByRole('button', { name: CTA }).click()
  await expect(page.getByRole('heading', { name: /new product feed/i })).toBeVisible()
  await expect(page.locator('#data-feed-type')).toContainText('Google Merchant Center Feed')
  await page.getByRole('textbox', { name: 'Name' }).fill(name)
  await page.getByRole('textbox', { name: 'Slug' }).fill(slug)
  await page.getByRole('button', { name: /^create feed$/i }).click()
  await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
}

// Every test changes the one shared store's storefront URL.
test.describe.configure({ mode: 'serial' })

test.describe('product feeds', () => {
  let originalUrl: string | null = null

  test.beforeEach(async ({ page }) => {
    const creds = await login(page)
    const store = await adminRequest<{ storefront_url: string | null }>(
      page,
      creds,
      'get',
      '/store',
    )
    originalUrl = store.storefront_url
  })

  test.afterEach(async ({ page }) => {
    await setStorefrontUrl(page, await login(page), originalUrl)
  })

  test('creates a feed, lists its files and regenerates it', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, STOREFRONT_URL)
    await gotoIndex(page, FEEDS_PATH(creds.store_id), CTA)

    const slug = `e2e-google-${Date.now()}`
    const name = `E2E Google ${slug}`
    await createFeed(page, name, slug)

    // The files appear once the background run has written them.
    const files = section(page, /^files/i)
    const file = files
      .getByRole('row')
      .filter({ hasText: `/feeds/${slug}.xml` })
      .first()
    await expect(file.getByText('Ready')).toBeVisible({ timeout: 60_000 })
    await expect(file.getByText(new RegExp(`${STOREFRONT_URL}/[a-z]{2}/`))).toBeVisible()
    await expect(file.getByRole('button', { name: /copy address/i })).toBeVisible()

    await page.getByRole('button', { name: /regenerate now/i }).click()
    await expect(page.getByText(/generating new files/i)).toBeVisible()
    await expect(file.getByText('Ready')).toBeVisible({ timeout: 60_000 })

    await page.goto(FEEDS_PATH(creds.store_id))
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })
  })

  test('points to the storefront setting while no storefront URL is set', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, null)
    await gotoIndex(page, FEEDS_PATH(creds.store_id), CTA)

    const slug = `e2e-no-url-${Date.now()}`
    await createFeed(page, `E2E No URL ${slug}`, slug)

    const files = section(page, /^files/i)
    await expect(files.getByText('No storefront URL').first()).toBeVisible({ timeout: 60_000 })
    await expect(files.getByText(`/feeds/${slug}.xml`)).toHaveCount(0)

    await page
      .getByRole('main')
      .getByRole('link', { name: /storefront settings/i })
      .click()
    await expect(page).toHaveURL(/\/settings\/storefront/)
  })

  test('turns a feed off and deletes it', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, STOREFRONT_URL)
    await gotoIndex(page, FEEDS_PATH(creds.store_id), CTA)

    const slug = `e2e-off-${Date.now()}`
    const name = `E2E Off ${slug}`
    await createFeed(page, name, slug)

    await page.getByRole('button', { name: /^edit$/i }).click()
    await page.getByRole('switch', { name: /active/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/turned off, so it has no files/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /regenerate now/i })).toHaveCount(0)

    await page.goto(FEEDS_PATH(creds.store_id))
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })
    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(rowButton(page, name)).toHaveCount(0, { timeout: 15_000 })
  })
})
