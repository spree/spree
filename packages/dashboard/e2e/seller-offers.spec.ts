import { expect, test } from '@playwright/test'
import {
  adminRequest,
  FIXTURE_SELLER_PASSWORD,
  FIXTURE_SELLER_WRITER_EMAIL,
  login,
  SELLER_PANEL,
  seedRecord,
  sellerLogin,
} from './helpers'

test.describe('seller offers', () => {
  // Closing a product stops new offers and leaves the existing ones, so the
  // seller still opens, edits and takes down what they listed
  // (docs/plans/6.0-seller-master-catalog-listings.md, Decision 2).
  test('a seller keeps editing an offer after its product closes to sellers', async ({
    page,
    browser,
    request,
  }) => {
    // Two sign-ins and a seeded product before the page under test opens.
    test.setTimeout(60_000)
    const session = await login(page)
    const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
      page,
      session,
      'get',
      '/channels',
    )
    const name = `E2E Offer Lamp ${Date.now()}`
    // Published on the default channel: the seller catalog lists only what the
    // store sells there.
    const product = await seedRecord(page, session, '/products', {
      name,
      status: 'active',
      publications: [{ channel_id: channels.data.find((channel) => channel.default)?.id }],
      variants: [
        {
          options: [],
          prices: [{ amount: '20.00', currency: 'USD' }],
        },
      ],
    })

    const opened = await adminRequest<{ open_to_sellers: boolean; status: string }>(
      page,
      session,
      'patch',
      `/products/${product.id}`,
      { open_to_sellers: true },
    )
    expect(opened.open_to_sellers).toBe(true)

    const context = await browser.newContext()
    const sellerPage = await context.newPage()

    try {
      const home = await sellerLogin(sellerPage, FIXTURE_SELLER_WRITER_EMAIL)
      const sellerId = home.split('/').pop() as string

      // Seeded through the API: listing an offer is not what this spec is
      // about, and a separate request context keeps the panel's session.
      const auth = await request.post(`${SELLER_PANEL}/api/v3/seller/auth/login`, {
        data: { email: FIXTURE_SELLER_WRITER_EMAIL, password: FIXTURE_SELLER_PASSWORD },
      })
      const { token } = await auth.json()
      const headers = { Authorization: `Bearer ${token}`, 'X-Spree-Seller-Id': sellerId }
      const created = await request.post(
        `${SELLER_PANEL}/api/v3/seller/master_products/${product.id}/variants`,
        {
          headers,
          data: {
            sku: `E2E-OFFER-${Date.now()}`,
            prices: [{ amount: '18.00', currency: 'USD' }],
          },
        },
      )
      expect(created.ok(), await created.text()).toBeTruthy()
      const offer = await created.json()

      await adminRequest(page, session, 'patch', `/products/${product.id}`, {
        open_to_sellers: false,
      })

      // The form, not a retry screen: the product no longer appears in the
      // catalog the seller browses, but their own offer still carries it.
      //
      // The seller profile fails on the first load, so the page offers a
      // retry. Retrying must not ask the catalog for the closed product, which
      // would 404 and keep the retry screen up.
      let failProfile = true
      await sellerPage.route('**/api/v3/seller/profile*', (route) =>
        failProfile ? route.fulfill({ status: 500, body: '{}' }) : route.continue(),
      )
      await sellerPage.goto(`${home}/offers/${offer.id}`)
      const retry = sellerPage.getByRole('button', { name: 'Try again' })
      await expect(retry).toBeVisible({ timeout: 20_000 })
      failProfile = false
      await retry.click()
      await expect(sellerPage.getByRole('heading', { name })).toBeVisible({ timeout: 20_000 })
      const sku = `E2E-OFFER-EDITED-${Date.now()}`
      await sellerPage.getByRole('textbox', { name: 'SKU', exact: true }).fill(sku)
      await sellerPage.getByRole('button', { name: /^save$/i }).click()
      await expect(sellerPage.getByText('Offer saved')).toBeVisible({ timeout: 20_000 })

      // The edit landed, and saving the loaded form kept the price rather
      // than replacing the set with an empty one.
      const saved = await request.get(
        `${SELLER_PANEL}/api/v3/seller/variants/${offer.id}?expand=prices`,
        { headers },
      )
      const body = await saved.json()
      expect(body.sku).toBe(sku)
      const prices = body.prices as { amount: string; currency: string }[]
      expect(prices.map((price) => [price.currency, price.amount])).toEqual([['USD', '18.00']])
    } finally {
      await context.close()
    }
  })
})
