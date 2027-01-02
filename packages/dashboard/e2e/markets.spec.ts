import { expect, type Page, test } from '@playwright/test'
import { gotoIndex, login, openRowMenu, rowButton } from './helpers'

const MARKETS_PATH = (storeId: string) => `/${storeId}/settings/markets`
const CTA = /add market/i

/**
 * Drive the "Add market" sheet. `countries` are picked through the
 * `CountryMultiCombobox` — same pattern as `fillAddressForm` in `helpers.ts`,
 * but we expect multiple matches per typed term so we click each one in turn.
 *
 * `currency`/`default_locale` default to the store's defaults (USD / en) and
 * are usually fine left alone — only override when the test cares about the
 * specific value.
 */
/** A supported locale to add: `search` is typed into the picker, `label`
 *  matches the rendered `CODE — Name` option (and the resulting chip). */
type LocalePick = { search: string; label: RegExp }

async function createMarket(
  page: Page,
  attrs: { name: string; countries: string[]; supportedLocales?: LocalePick[] },
) {
  await page.getByRole('button', { name: /add market/i }).click()
  await expect(page.getByRole('heading', { name: /add market/i })).toBeVisible()

  await page.locator('#market-name').fill(attrs.name)

  for (const country of attrs.countries) {
    await page.getByPlaceholder(/^search countries/i).fill(country)
    await page.getByRole('option', { name: country }).first().click()
  }

  for (const locale of attrs.supportedLocales ?? []) {
    await addSupportedLocale(page, locale)
  }

  // The sheet's plugin slot, filled by src/testing/slot-probes.tsx.
  await expect(page.getByText('Slot probe: market.form_fields (new)')).toBeVisible()
  await page.getByRole('button', { name: /create market/i }).click()
}

/**
 * Add one locale to the "Supported locales" chips picker (`LocaleSelect`,
 * multi-select). The picker offers the full canonical translation-locale set
 * (`Spree::Locales::ALL`) — including regional variants like `pt-BR` that the
 * store doesn't already use — so options are searchable: type, then click the
 * matching `CODE — Name` option.
 */
async function addSupportedLocale(page: Page, { search, label }: LocalePick) {
  const input = page.locator('#market-supported-locales')
  await input.click()
  await input.fill(search)
  await page.getByRole('option', { name: label }).first().click()
  // The selection renders as a chip with the same `CODE — Name` label.
  await expect(page.getByText(label).first()).toBeVisible()
}

// The seeded default store creates a default market for `US` via
// `Store#ensure_default_market` (anchored to `default_country_code = 'US'`),
// plus a EUR market anchored to `Germany` (so the store is multi-currency —
// see `global-setup.ts`). `Spree::MarketCountry#country_unique_per_store`
// rejects re-assigning a country to a second market in the same store, so
// every test below picks from countries *not* already covered by the US or
// EUR markets — i.e. avoid `US`/`Germany`, drawing from the North America +
// EU_VAT shipping zones seeded in `global-setup.ts`.
test.describe('markets', () => {
  test('lists markets', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)
  })

  test("shows each market's tax engine and business entity on request", async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)
    await expect(page.getByRole('columnheader', { name: /^business entity$/i })).toHaveCount(0)

    await page.getByRole('button', { name: /^columns$/i }).click()
    await page.getByRole('menuitemcheckbox', { name: /^tax engine$/i }).click()
    await page.getByRole('menuitemcheckbox', { name: /^business entity$/i }).click()
    await page.keyboard.press('Escape')

    await expect(page.getByRole('columnheader', { name: /^tax engine$/i })).toBeVisible()
    await expect(page.getByRole('columnheader', { name: /^business entity$/i })).toBeVisible()
    // A market that chose neither runs on the store's defaults, named.
    await expect(page.getByRole('cell', { name: /^default \(.+\)$/i }).first()).toBeVisible({
      timeout: 15_000,
    })
  })

  test('creates a new market', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    const name = `E2E Market ${Date.now()}`
    await createMarket(page, { name, countries: ['Canada'] })

    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })
  })

  test('creates a market with non-standard regional supported locales', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    // Regional variants the store does not already use — these were unselectable
    // before the picker offered the full translation-locale set. Picking them
    // here exercises both selectability and persistence.
    const name = `E2E Locale Market ${Date.now()}`
    await createMarket(page, {
      name,
      countries: ['Mexico'],
      supportedLocales: [
        { search: 'pt-BR', label: /pt-br — /i },
        { search: 'zh-CN', label: /zh-cn — /i },
      ],
    })

    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    // Reopen the market and confirm the regional variants persisted as chips.
    await rowButton(page, name).click()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(/pt-br — /i).first()).toBeVisible()
    await expect(page.getByText(/zh-cn — /i).first()).toBeVisible()
  })

  test('edits a market', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const original = `E2E Edit Market ${suffix}`
    const updated = `${original} (updated)`

    // Austria, not Germany — the seeded EUR market already owns Germany.
    await createMarket(page, { name: original, countries: ['Austria'] })
    await expect(rowButton(page, original)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, original).click()
    await expect(page.getByRole('heading', { name: original })).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('#market-name')).toHaveValue(original)

    await page.locator('#market-name').fill(updated)
    // Name the built-in engine explicitly rather than inheriting the default,
    // so reopening proves the saved provider matches the catalog's entry.
    await page.locator('#market-tax-provider').click()
    await page.getByRole('option', { name: /^spree tax rates$/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(rowButton(page, updated)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, updated).click()
    await expect(page.getByRole('heading', { name: updated })).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('#market-tax-provider')).toHaveText(/^spree tax rates$/i)
  })

  test('saves the return window and withdrawal period, and blank for neither', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    const name = `E2E Returns Market ${Date.now()}`
    await createMarket(page, { name, countries: ['Spain'] })
    await rowButton(page, name).click()

    const returnWindow = page.getByLabel(/^return window$/i)
    const withdrawalPeriod = page.getByLabel(/^withdrawal period$/i)
    await expect(returnWindow).toHaveValue('30', { timeout: 15_000 })
    await expect(withdrawalPeriod).toHaveValue('14')

    await returnWindow.fill('60')
    await withdrawalPeriod.fill('')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('heading', { name })).toHaveCount(0, { timeout: 15_000 })

    await page.reload()
    await rowButton(page, name).click()
    await expect(returnWindow).toHaveValue('60', { timeout: 15_000 })
    await expect(withdrawalPeriod).toHaveValue('')
  })

  // The test app installs no engine with setup checks, so one is answered
  // here: E2E Fussy reports a location it ships from without an address.
  test('warns when the chosen tax engine finds a problem in the store setup', async ({ page }) => {
    await page.route('**/api/v3/admin/tax_providers', async (route) => {
      const body = await (await route.fetch()).json()
      body.data.push({
        ...body.data[0],
        id: 'e2e_fussy',
        name: 'E2E Fussy',
        default: false,
        available: true,
        unsupported_capabilities: [],
        setup_issues: [
          {
            key: 'origin_address_incomplete',
            label: 'Back room has no full address',
            description: 'Add it in Settings → Stock locations.',
            highlights: ['Back room'],
          },
          // One it still calculates with, offered for review.
          {
            key: 'company_code_missing',
            label: 'Europe sells as a business entity with no company code',
            highlights: ['Europe'],
            blocking: false,
          },
        ],
      })
      await route.fulfill({ json: body })
    })
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByRole('heading', { name: /add market/i })).toBeVisible()
    const warning = page.getByText(/^e2e fussy cannot calculate tax until this is fixed$/i)
    await expect(warning).toHaveCount(0)

    await page.locator('#market-tax-provider').click()
    await page.getByRole('option', { name: /^e2e fussy$/i }).click()
    await expect(warning).toBeVisible()
    await expect(page.getByText(/back room has no full address/i)).toBeVisible()
    await expect(page.locator('strong', { hasText: /^Back room$/ })).toBeVisible()

    // Listed apart, under a title that does not say tax cannot be calculated.
    const review = page.getByRole('alert').filter({ hasText: /^check the setup of e2e fussy/i })
    await expect(review).toContainText(/europe sells as a business entity with no company code/i)
    await expect(review).not.toContainText(/back room/i)

    await page.locator('#market-tax-provider').click()
    await page.getByRole('option', { name: /^spree tax rates$/i }).click()
    await expect(warning).toHaveCount(0)
    await expect(review).toHaveCount(0)
  })

  test('deletes a market', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, MARKETS_PATH(creds.store_id), CTA)

    const name = `E2E Delete Market ${Date.now()}`
    // The seeded default market keeps the store from going empty, so deleting
    // this fresh non-default market is allowed. `can_be_deleted?` blocks the
    // default and the last-remaining market — neither applies here.
    await createMarket(page, { name, countries: ['France'] })
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    // Delete lives on the row-action kebab.
    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete market\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, name)).toHaveCount(0, { timeout: 15_000 })
  })
})
