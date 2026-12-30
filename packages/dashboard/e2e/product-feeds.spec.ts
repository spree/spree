import { expect, type Page, test } from '@playwright/test'
import { adminRequest, type E2ELoginSession, login, section } from './helpers'

const FEEDS_PATH = (storeId: string) => `/${storeId}/settings/product-feeds`
const NAME = 'Google Merchant Center'
const CHATGPT = 'ChatGPT'
const STOREFRONT_URL = 'https://feeds.example.com'

async function setStorefrontUrl(page: Page, creds: E2ELoginSession, url: string | null) {
  await adminRequest(page, creds, 'patch', '/store', { storefront_url: url })
}

// A store has one feed of each type, so one left behind would already be enabled.
async function deleteFeeds(page: Page, creds: E2ELoginSession) {
  const { data } = await adminRequest<{ data: { id: string }[] }>(page, creds, 'get', '/data_feeds')
  for (const { id } of data) await adminRequest(page, creds, 'delete', `/data_feeds/${id}`)
}

const feedRow = (page: Page, name = NAME) =>
  page.getByRole('main').getByRole('listitem').filter({ hasText: name })

async function enableFeed(page: Page, storeId: string, name = NAME) {
  await page.goto(FEEDS_PATH(storeId))
  await feedRow(page, name).getByRole('button', { name: 'Enable' }).click({ timeout: 15_000 })
  await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
  await expect(page).toHaveURL(/product-feeds\/df_/)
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
    await deleteFeeds(page, creds)
  })

  test.afterEach(async ({ page }) => {
    const creds = await login(page)
    await deleteFeeds(page, creds)
    await setStorefrontUrl(page, creds, originalUrl)
  })

  test('enables a feed, lists its files and regenerates it', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, STOREFRONT_URL)
    await enableFeed(page, creds.store_id)

    // The files appear once the background run has written them.
    const file = section(page, /^files/i)
      .getByRole('row')
      .filter({ hasText: '/feeds/google.xml' })
      .first()
    await expect(file.getByText('Ready')).toBeVisible({ timeout: 60_000 })
    await expect(file).toContainText(`${STOREFRONT_URL}/`)
    await expect(file.getByRole('button', { name: /copy address/i })).toBeVisible()

    await page.getByRole('button', { name: /regenerate now/i }).click()
    await expect(page.getByText(/generating new files/i)).toBeVisible()
    await expect(file.getByText('Ready')).toBeVisible({ timeout: 60_000 })

    await page.goto(FEEDS_PATH(creds.store_id))
    await expect(feedRow(page).getByRole('switch')).toBeChecked({ timeout: 15_000 })
    await expect(feedRow(page).getByRole('button', { name: 'Enable' })).toHaveCount(0)
    await feedRow(page).getByRole('link', { name: 'View files' }).click()
    await expect(file).toBeVisible({ timeout: 15_000 })
  })

  test('points to the storefront setting while no storefront URL is set', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, null)
    await enableFeed(page, creds.store_id)

    const files = section(page, /^files/i)
    await expect(files.getByText('No storefront URL').first()).toBeVisible({ timeout: 60_000 })
    await expect(files.getByText('/feeds/google.xml')).toHaveCount(0)

    await page
      .getByRole('main')
      .getByRole('link', { name: /storefront settings/i })
      .click()
    await expect(page).toHaveURL(/\/settings\/storefront/)
  })

  test('changes the address of a feed and turns it off and on', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, STOREFRONT_URL)
    await enableFeed(page, creds.store_id)

    await page.getByRole('button', { name: /^edit$/i }).click()
    await page.getByRole('textbox', { name: 'Slug' }).fill('google-shopping')
    await page.getByRole('button', { name: /^save$/i }).click()
    const files = section(page, /^files/i)
    await expect(files.getByText('/feeds/google-shopping.xml').first()).toBeVisible({
      timeout: 60_000,
    })

    await page.goto(FEEDS_PATH(creds.store_id))
    const toggle = feedRow(page).getByRole('switch')
    await toggle.click({ timeout: 15_000 })
    const dialog = page.getByRole('dialog')
    await expect(dialog).toContainText(`Turn off ${NAME}?`)
    await dialog.getByRole('button', { name: /cancel/i }).click()
    await expect(toggle).toBeChecked()
    await toggle.click()
    await dialog.getByRole('button', { name: 'Turn off' }).click()
    await expect(feedRow(page).getByText('Inactive')).toBeVisible({ timeout: 15_000 })
    await feedRow(page).getByRole('link', { name: 'View files' }).click()
    await expect(page.getByText(/turned off, so it has no files/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /regenerate now/i })).toHaveCount(0)

    await page.goto(FEEDS_PATH(creds.store_id))
    await toggle.click({ timeout: 15_000 })
    await expect(feedRow(page).getByText(/last generated/i)).toBeVisible({ timeout: 60_000 })
  })

  test('enables the ChatGPT feed for one market and moves it to another', async ({ page }) => {
    const creds = await login(page)
    await setStorefrontUrl(page, creds, STOREFRONT_URL)
    const marketName = `Feed test market ${Date.now()}`
    const market = await adminRequest<{ id: string }>(page, creds, 'post', '/markets', {
      name: marketName,
      currency: 'JPY',
      country_codes: ['JP'],
      default_locale: 'ja',
    })

    try {
      await enableFeed(page, creds.store_id, CHATGPT)
      const files = section(page, /^files/i)
      const address = files.getByText('/feeds/openai.jsonl')
      await expect(address).toHaveCount(1, { timeout: 60_000 })
      await expect(files.getByText('Ready')).toBeVisible({ timeout: 60_000 })

      await page.getByRole('button', { name: /^edit$/i }).click()
      await page.getByRole('combobox', { name: 'Market' }).click()
      await page.getByRole('option', { name: marketName }).click()
      await page.getByRole('button', { name: /^save$/i }).click()

      await expect(address).toHaveText(`${STOREFRONT_URL}/jp/ja/feeds/openai.jsonl`, {
        timeout: 60_000,
      })
      await expect(files.getByText('Ready')).toBeVisible({ timeout: 60_000 })
    } finally {
      await adminRequest(page, creds, 'delete', `/markets/${market.id}`)
    }
  })
})
