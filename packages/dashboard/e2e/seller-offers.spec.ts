import { type APIRequestContext, type Browser, expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  clickBulkAction,
  type E2ELoginSession,
  FIXTURE_SELLER_PASSWORD,
  FIXTURE_SELLER_WRITER_EMAIL,
  login,
  SELLER_PANEL,
  seedRecord,
  sellerLogin,
} from './helpers'

/**
 * A marketplace product open to sellers. Published on the default channel:
 * the seller catalog lists only what the store sells there.
 */
async function seedOpenProduct(page: Page, session: E2ELoginSession, name: string) {
  const channels = await adminRequest<{ data: { id: string; default: boolean }[] }>(
    page,
    session,
    'get',
    '/channels',
  )
  const product = await seedRecord(page, session, '/products', {
    name,
    status: 'active',
    publications: [{ channel_id: channels.data.find((channel) => channel.default)?.id }],
    variants: [{ options: [], prices: [{ amount: '20.00', currency: 'USD' }] }],
  })
  await adminRequest(page, session, 'patch', `/products/${product.id}`, { open_to_sellers: true })
  return product
}

/**
 * The panel seller signed in on its own page, plus Seller API headers for
 * seeding. A separate request context keeps the panel's session intact.
 */
async function signInSeller(browser: Browser, request: APIRequestContext) {
  const context = await browser.newContext()
  const sellerPage = await context.newPage()
  const home = await sellerLogin(sellerPage, FIXTURE_SELLER_WRITER_EMAIL)
  const auth = await request.post(`${SELLER_PANEL}/api/v3/seller/auth/login`, {
    data: { email: FIXTURE_SELLER_WRITER_EMAIL, password: FIXTURE_SELLER_PASSWORD },
  })
  const { token } = await auth.json()
  const headers = {
    Authorization: `Bearer ${token}`,
    'X-Spree-Seller-Id': home.split('/').pop() as string,
  }
  return { context, sellerPage, home, headers }
}

/** Lists an offer through the Seller API, which is not what these specs test. */
async function seedOffer(
  request: APIRequestContext,
  headers: Record<string, string>,
  productId: string,
  data: object,
) {
  const created = await request.post(
    `${SELLER_PANEL}/api/v3/seller/master_products/${productId}/variants`,
    { headers, data },
  )
  expect(created.ok(), await created.text()).toBeTruthy()
  return (await created.json()) as { id: string }
}

test.describe('seller offers', () => {
  // Two sign-ins and seeded products before the page under test opens.
  test.beforeEach(() => test.setTimeout(60_000))

  // Closing a product stops new offers and leaves the existing ones, so the
  // seller still opens, edits and takes down what they listed
  // (docs/plans/6.0-seller-master-catalog-listings.md, Decision 2).
  test('a seller keeps editing an offer after its product closes to sellers', async ({
    page,
    browser,
    request,
  }) => {
    const session = await login(page)
    const name = `E2E Offer Lamp ${Date.now()}`
    const product = await seedOpenProduct(page, session, name)
    const { context, sellerPage, home, headers } = await signInSeller(browser, request)

    try {
      const offer = await seedOffer(request, headers, product.id, {
        sku: `E2E-OFFER-${Date.now()}`,
        // A compare-at price, and a price in a currency the store does not
        // trade in, which the form has no column for.
        prices: [
          { amount: '18.00', compare_at_amount: '25.00', currency: 'USD' },
          { amount: '2000', currency: 'JPY' },
        ],
      })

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

      // The edit landed, and saving the loaded form kept every price as it
      // was: `prices` replaces the set, so anything not sent back is deleted.
      const saved = await request.get(
        `${SELLER_PANEL}/api/v3/seller/variants/${offer.id}?expand=prices`,
        { headers },
      )
      const body = await saved.json()
      expect(body.sku).toBe(sku)
      const prices = body.prices as {
        amount: string
        compare_at_amount: string | null
        currency: string
      }[]
      expect(
        prices.map((price) => [price.currency, price.amount, price.compare_at_amount]).sort(),
      ).toEqual([
        ['JPY', '2000', null],
        ['USD', '18.00', '25.00'],
      ])
    } finally {
      await context.close()
    }
  })

  // Each submission is its own review, so one can be refused while another
  // goes through; the seller must hear about both.
  test('a bulk submit reports the offers it could not send', async ({ page, browser, request }) => {
    const session = await login(page)
    const stamp = Date.now()
    const priced = await seedOpenProduct(page, session, `E2E Bulk Offer Priced ${stamp}`)
    const unpriced = await seedOpenProduct(page, session, `E2E Bulk Offer Unpriced ${stamp}`)
    const { context, sellerPage, home, headers } = await signInSeller(browser, request)

    try {
      const pricedSku = `E2E-BULK-PRICED-${stamp}`
      const unpricedSku = `E2E-BULK-UNPRICED-${stamp}`
      await seedOffer(request, headers, priced.id, {
        sku: pricedSku,
        prices: [{ amount: '18.00', currency: 'USD' }],
      })
      // No price: submitting it is refused.
      await seedOffer(request, headers, unpriced.id, { sku: unpricedSku })

      await sellerPage.goto(`${home}/offers`)
      for (const sku of [pricedSku, unpricedSku]) {
        await sellerPage
          .getByRole('row')
          .filter({ hasText: sku })
          .getByRole('checkbox', { name: /select row/i })
          .check({ timeout: 20_000 })
      }
      await clickBulkAction(sellerPage, /submit for review/i)
      await sellerPage
        .getByRole('alertdialog')
        .or(sellerPage.getByRole('dialog'))
        .getByRole('button', { name: /submit for review/i })
        .click()

      await expect(sellerPage.getByText('Submitted 1 offers for review')).toBeVisible({
        timeout: 20_000,
      })
      await expect(sellerPage.getByText(/Offers not submitted: 1\./)).toBeVisible()
    } finally {
      await context.close()
    }
  })

  // An offer is listed against one product, so picking two must say so
  // rather than quietly keep the first.
  test('picking two products for a new offer asks for one', async ({ page, browser, request }) => {
    const session = await login(page)
    const prefix = `E2E Pick One ${Date.now()}`
    await seedOpenProduct(page, session, `${prefix} A`)
    await seedOpenProduct(page, session, `${prefix} B`)
    const { context, sellerPage, home } = await signInSeller(browser, request)

    try {
      await sellerPage.goto(`${home}/offers`)
      await sellerPage.getByRole('button', { name: /^list an offer$/i }).click()
      const picker = sellerPage.getByRole('dialog')
      await picker.getByRole('searchbox').fill(prefix)
      for (const suffix of ['A', 'B']) {
        const option = picker.getByRole('button', { name: new RegExp(`${prefix} ${suffix}`) })
        await expect(option).toBeVisible({ timeout: 15_000 })
        await option.click()
      }
      await picker.getByRole('button', { name: /^list an offer$/i }).click()

      await expect(sellerPage.getByText(/^Pick one product\./)).toBeVisible({ timeout: 10_000 })
      // Still open, with both picks staged for the seller to narrow down.
      await expect(picker.getByText('2 selected')).toBeVisible()
      await expect(sellerPage).not.toHaveURL(/\/offers\/new/)
    } finally {
      await context.close()
    }
  })
})
