import { expect, type Page, test } from '@playwright/test'
import {
  addListFilter,
  adminRequest,
  deleteSeededRecords,
  gotoIndex,
  login,
  searchList,
  seedRecord,
  waitForToastsToClear,
} from './helpers'
import { card, categorizationCard, createProduct, inventoryCard } from './products-helpers'

const STORE_PATH = (storeId: string) => `/${storeId}/settings/store`

const giftCardSwitch = (page: Page) =>
  page.getByRole('switch', { name: /this product is a gift card/i })

async function saveProduct(page: Page) {
  await page.getByRole('button', { name: /save product/i }).click()
  await expect(page.getByText(/product saved/i)).toBeVisible({ timeout: 30_000 })
  await waitForToastsToClear(page)
}

const row = (page: Page, name: string) => page.getByRole('row').filter({ hasText: name })

test.describe('gift card products', () => {
  test.afterEach(({ page }) => deleteSeededRecords(page))

  test('selling a product as a gift card hides stock, tax and shipping', async ({ page }) => {
    const creds = await login(page)
    await createProduct(page, creds.store_id, `E2E Gift Card ${Date.now()}`)

    await expect(inventoryCard(page)).toBeVisible()
    await expect(card(page, /^Tax$/)).toBeVisible()
    await expect(categorizationCard(page).getByText(/shipping profile/i)).toBeVisible()

    await giftCardSwitch(page).click()

    await expect(inventoryCard(page)).toHaveCount(0)
    await expect(card(page, /^Tax$/)).toHaveCount(0)
    await expect(categorizationCard(page).getByText(/shipping profile/i)).toHaveCount(0)

    await saveProduct(page)
    await page.reload()

    await expect(giftCardSwitch(page)).toBeChecked({ timeout: 15_000 })
    await expect(inventoryCard(page)).toHaveCount(0)
    await expect(card(page, /^Tax$/)).toHaveCount(0)
  })

  test('the store sets how long a bought gift card stays spendable', async ({ page }) => {
    const creds = await login(page)
    await page.goto(STORE_PATH(creds.store_id))

    const validity = page.getByLabel(/gift card validity/i)
    await expect(validity).toBeVisible({ timeout: 15_000 })

    await validity.fill('365')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })

    await page.reload()
    await expect(page.getByLabel(/gift card validity/i)).toHaveValue('365', { timeout: 15_000 })

    // Cleared, a bought card never expires — and the next run starts clean.
    await page.getByLabel(/gift card validity/i).fill('')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })
    await page.reload()
    await expect(page.getByLabel(/gift card validity/i)).toHaveValue('', { timeout: 15_000 })
  })

  test('a product that has been ordered can no longer change to a gift card', async ({ page }) => {
    const session = await login(page)
    const stamp = Date.now()
    const sku = `E2E-ORDERED-${stamp}`
    const locations = await adminRequest<{ data: { id: string }[] }>(
      page,
      session,
      'get',
      '/stock_locations',
    )
    // A draft order only takes products its channel sells.
    const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      session,
      'get',
      '/channels',
    )
    const product = await seedRecord(page, session, '/products', {
      name: `E2E Ordered Product ${stamp}`,
      status: 'active',
      prices: [{ amount: '25.00', currency: 'USD' }],
      publications: [{ channel_id: channels.data.find((channel) => channel.default)?.id }],
      variants: [
        {
          options: [],
          sku,
          track_inventory: true,
          stock_levels: [{ stock_location_id: locations.data[0].id, count_on_hand: 10 }],
        },
      ],
    })
    const variants = await adminRequest<{ data: { id: string }[] }>(
      page,
      session,
      'get',
      `/variants?q[sku_eq]=${sku}`,
    )
    await seedRecord(page, session, '/orders', {
      email: `e2e-ordered-${stamp}@example.com`,
      items: [{ variant_id: variants.data[0].id, quantity: 1 }],
    })

    await page.goto(`/${session.store_id}/products/${product.id}`)

    await expect(giftCardSwitch(page)).toBeDisabled({ timeout: 15_000 })
    await expect(page.getByText(/has been ordered, so it can't be switched/i)).toBeVisible()
  })

  test('the products list filters to gift cards', async ({ page }) => {
    const session = await login(page)
    const stamp = `${Date.now()}`
    const giftCard = `E2E Filter Gift Card ${stamp}`
    const regular = `E2E Filter Regular ${stamp}`
    for (const [name, gift_card] of [
      [giftCard, true],
      [regular, false],
    ] as const) {
      await seedRecord(page, session, '/products', {
        name,
        status: 'active',
        gift_card,
        prices: [{ amount: '25.00', currency: 'USD' }],
      })
    }

    await gotoIndex(page, `/${session.store_id}/products`, /add product/i)
    await searchList(page, /^search…$/i, stamp)
    await expect(row(page, regular)).toBeVisible({ timeout: 15_000 })

    await addListFilter(page, /^gift card$/i, /^yes$/i)

    await expect(row(page, giftCard)).toBeVisible({ timeout: 15_000 })
    await expect(row(page, regular)).toBeHidden()
  })
})
