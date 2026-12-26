import { expect, type Page, test } from '@playwright/test'
import { fillAddressForm, gotoIndex, login, rowButton } from './helpers'

const ENTITIES_PATH = (storeId: string) => `/${storeId}/settings/business-entities`
const MARKETS_PATH = (storeId: string) => `/${storeId}/settings/markets`
const CTA = /add business entity/i

const AVALARA_CODE = '#business-entity-avalara-company-code'

// The test app installs no tax service (Avalara needs real credentials), so
// its tax engine is answered here as connected.
async function stubConnectedAvalara(page: Page) {
  await page.route(
    (url) => url.pathname.endsWith('/api/v3/admin/tax_providers'),
    async (route) => {
      const body = await (await route.fetch()).json()
      body.data.push({
        ...body.data[0],
        id: 'avalara',
        name: 'Avalara AvaTax',
        default: false,
        available: true,
        unsupported_capabilities: [],
        setup_issues: [],
      })
      await route.fulfill({ json: body })
    },
  )
}

/** The entity's sheet. The address opens a second one on top of it. */
function entitySheet(page: Page) {
  return page.getByRole('dialog').filter({ has: page.locator('#business-entity-name') })
}

test.describe('business entities', () => {
  test("edits the default entity's legal name and a tax number", async ({ page }) => {
    const session = await login(page)
    await gotoIndex(page, ENTITIES_PATH(session.store_id), CTA)

    // A store starts with one entity, and it is the default.
    const defaultRow = page.locator('tbody tr').filter({ hasText: /default/i })
    await expect(defaultRow).toHaveCount(1, { timeout: 15_000 })
    await defaultRow.locator('[data-business-entity-id]').click()

    const sheet = entitySheet(page)
    const name = `E2E Legal Name ${Date.now()}`
    // A real number: the server checks an EU VAT number's format and check digit.
    const vat = 'DE811907980'
    await sheet.locator('#business-entity-name').fill(name)

    // The default entity stays the default until another one takes over.
    await expect(sheet.getByRole('switch', { name: /^default$/i })).toBeDisabled()

    // A store that does not calculate tax through Avalara is not asked for its company code.
    await expect(sheet.locator(AVALARA_CODE)).toHaveCount(0)

    const taxNumber = sheet.getByRole('textbox', { name: /^number$/i })
    if ((await taxNumber.count()) === 0) {
      await sheet.getByRole('button', { name: /add tax number/i }).click()
      await sheet.getByRole('combobox', { name: /^kind$/i }).click()
      await page.getByRole('option', { name: /eu vat/i }).click()
    }
    await taxNumber.first().fill(vat)

    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/business entity updated/i).first()).toBeVisible({
      timeout: 15_000,
    })

    await rowButton(page, name).click()
    await expect(sheet.locator('#business-entity-name')).toHaveValue(name)
    await expect(taxNumber.first()).toHaveValue(vat)
    await expect(sheet.getByRole('combobox', { name: /^kind$/i }).first()).toHaveValue(/eu vat/i)
  })

  test('records the Avalara company code an entity reports its sales under', async ({ page }) => {
    await stubConnectedAvalara(page)
    const session = await login(page)
    await gotoIndex(page, ENTITIES_PATH(session.store_id), CTA)

    const stamp = Date.now()
    const name = `E2E Avalara Entity ${stamp}`
    const code = `E2E${stamp}`
    await page.getByRole('button', { name: CTA }).click()
    const sheet = entitySheet(page)
    await sheet.locator('#business-entity-name').fill(name)
    await sheet.locator(AVALARA_CODE).fill(code)
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, name).click()
    await expect(sheet.locator(AVALARA_CODE)).toHaveValue(code, { timeout: 15_000 })
    await sheet.getByRole('button', { name: /^cancel$/i }).click()

    // A company code names one company, so a second entity cannot take it.
    const other = `E2E Avalara Other ${stamp}`
    await page.getByRole('button', { name: CTA }).click()
    await sheet.locator('#business-entity-name').fill(other)
    await sheet.locator(AVALARA_CODE).fill(code)
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(sheet.getByText(`${name} already uses this company code`)).toBeVisible()
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(rowButton(page, other)).toHaveCount(0)

    // Blank again, and its sales go back under the integration's company code.
    await rowButton(page, name).click()
    await expect(sheet.locator(AVALARA_CODE)).toHaveValue(code, { timeout: 15_000 })
    await sheet.locator(AVALARA_CODE).fill('')
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/business entity updated/i).first()).toBeVisible({
      timeout: 15_000,
    })

    await rowButton(page, name).click()
    await expect(sheet.locator('#business-entity-name')).toHaveValue(name, { timeout: 15_000 })
    await expect(sheet.locator(AVALARA_CODE)).toHaveValue('')
    // A stubbed request can still be in flight when the page closes.
    await page.unrouteAll({ behavior: 'ignoreErrors' })
  })

  test('holds one EU VAT number per country', async ({ page }) => {
    const session = await login(page)
    await gotoIndex(page, ENTITIES_PATH(session.store_id), CTA)

    const name = `E2E VAT Entity ${Date.now()}`
    await page.getByRole('button', { name: CTA }).click()
    const sheet = entitySheet(page)
    await sheet.locator('#business-entity-name').fill(name)

    // Real numbers: the server checks an EU VAT number's format and check digit.
    const addEuVatNumber = async (index: number, number: string) => {
      await sheet.getByRole('button', { name: /add tax number/i }).click()
      await sheet
        .getByRole('combobox', { name: /^kind$/i })
        .nth(index)
        .click()
      await page.getByRole('option', { name: /eu vat/i }).click()
      await sheet
        .getByRole('textbox', { name: /^number$/i })
        .nth(index)
        .fill(number)
    }
    await addEuVatNumber(0, 'DE811907980')
    await addEuVatNumber(1, 'PL5252344078')

    // The same number twice is refused before it is sent.
    await addEuVatNumber(2, 'de 811907980')
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(sheet.getByText(/this number is already listed/i)).toBeVisible()

    // A second number for a country the company already has one in is refused by the server.
    await sheet
      .getByRole('textbox', { name: /^number$/i })
      .nth(2)
      .fill('DE100000008')
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(sheet.getByRole('alert')).toContainText(/second EU VAT number for Germany/i, {
      timeout: 15_000,
    })

    await sheet
      .getByRole('button', { name: /remove tax number/i })
      .nth(2)
      .click()
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    // Each saved number says which country issued it.
    await rowButton(page, name).click()
    await expect(sheet.getByRole('textbox', { name: /^number$/i })).toHaveCount(2, {
      timeout: 15_000,
    })
    await expect(sheet.getByText(/registered in: germany/i)).toBeVisible()
    await expect(sheet.getByText(/registered in: poland/i)).toBeVisible()
  })

  test('creates a second entity and assigns it to a market', async ({ page }) => {
    // Two settings pages and two sheets on each.
    test.slow()
    const session = await login(page)
    await gotoIndex(page, ENTITIES_PATH(session.store_id), CTA)

    const name = `E2E Entity ${Date.now()}`
    await page.getByRole('button', { name: CTA }).click()
    const sheet = entitySheet(page)
    await sheet.locator('#business-entity-name').fill(name)
    await sheet.locator('#business-entity-registration-number').fill('HRB 123456')

    // A number format without its counter is refused before it is sent.
    await sheet.locator('#business-entity-invoice_number_format').fill('E2E-{year}')
    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(sheet.getByText(/needs \{number\}/i)).toBeVisible()
    await sheet.locator('#business-entity-invoice_number_format').fill('E2E-{year}-{number}')

    // A company in a country that wants an invoice for every sale.
    await expect(sheet.locator('#business-entity-consumer-document')).toContainText(/^receipt$/i)
    await sheet.locator('#business-entity-consumer-document').click()
    await page.getByRole('option', { name: /^invoice$/i }).click()

    // What the documents print at their head and foot.
    await sheet.locator('#business-entity-invoice-title').fill('VAT invoice')
    await sheet.locator('#business-entity-invoice-footer').fill('IBAN DE89 3704 0044 0532 0130 00')

    // The registered address: no contact name and no company line.
    await sheet.getByRole('button', { name: /edit address/i }).click()
    await expect(page.locator('#addr-a1')).toBeVisible()
    await expect(page.locator('#addr-fn')).toHaveCount(0)
    await expect(page.locator('#addr-co')).toHaveCount(0)
    await fillAddressForm(page, {
      address1: 'Friedrichstrasse 1',
      city: 'Berlin',
      postalCode: '10117',
      phone: '5555555555',
      country: 'Germany',
    })
    await page
      .getByRole('dialog')
      .filter({ has: page.locator('#addr-a1') })
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(sheet.getByText('Friedrichstrasse 1')).toBeVisible()

    await sheet.getByRole('button', { name: /create business entity/i }).click()
    await expect(rowButton(page, name)).toBeVisible({ timeout: 15_000 })

    // The address was saved with the entity.
    await rowButton(page, name).click()
    await expect(sheet.getByText('Friedrichstrasse 1')).toBeVisible({ timeout: 15_000 })
    await expect(sheet.locator('#business-entity-invoice_number_format')).toHaveValue(
      'E2E-{year}-{number}',
    )
    await expect(sheet.locator('#business-entity-consumer-document')).toContainText(/^invoice$/i)
    await expect(sheet.locator('#business-entity-invoice-title')).toHaveValue('VAT invoice')
    await expect(sheet.locator('#business-entity-invoice-footer')).toHaveValue(
      'IBAN DE89 3704 0044 0532 0130 00',
    )
    await sheet.getByRole('button', { name: /^cancel$/i }).click()

    // A new market, so no other spec's market changes who invoices its orders.
    const market = `E2E Entity Market ${Date.now()}`
    await gotoIndex(page, MARKETS_PATH(session.store_id), /add market/i)
    await page.getByRole('button', { name: /add market/i }).click()
    await page.locator('#market-name').fill(market)
    await page.getByPlaceholder(/^search countries/i).fill('Belgium')
    await page.getByRole('option', { name: 'Belgium' }).first().click()

    // Nothing chosen means the store's default entity.
    await expect(page.locator('#market-business-entity')).toContainText(/^default \(/i)
    await page.locator('#market-business-entity').click()
    await page.getByRole('option', { name }).click()
    await page.getByRole('button', { name: /create market/i }).click()
    await expect(rowButton(page, market)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, market).click()
    await expect(page.locator('#market-business-entity')).toContainText(name, { timeout: 15_000 })
  })
})
