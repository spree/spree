import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  type E2ELoginSession,
  login,
  saveCustomFieldInSheet,
  withCustomFieldDefinition,
} from './helpers'

const PAYMENTS_PATH = (storeId: string) => `/${storeId}/settings/payment-methods`

type PaymentMethodRecord = { id: string; name: string; position: number }

async function openPayments(page: Page, storeId: string) {
  await page.goto(PAYMENTS_PATH(storeId))
  await expect(page.getByRole('heading', { name: /^payment providers$/i })).toBeVisible({
    timeout: 15_000,
  })
}

/** A payment method's row, provider or manual, by its name. */
function methodRow(page: Page, name: string) {
  return page.locator(`[data-payment-method="${name}"]`)
}

/** Deletes the method open in the edit sheet, through its confirmation. */
async function deleteFromSheet(page: Page) {
  await page
    .getByRole('dialog')
    .getByRole('button', { name: /^delete$/i })
    .click()
  await expect(page.getByRole('heading', { name: /delete payment method\?/i })).toBeVisible()
  await page
    .getByRole('button', { name: /^delete$/i })
    .last()
    .click()
}

async function seedCheck(page: Page, creds: E2ELoginSession, name: string) {
  return adminRequest<PaymentMethodRecord>(page, creds, 'post', '/payment_methods', {
    type: 'check',
    name,
    active: true,
    storefront_visible: true,
  })
}

// A provider's Connect row shows only while the store has none of it, so the
// lifecycle tests run in order against the shared database and each removes
// what it added.
test.describe.configure({ mode: 'serial' })

test.describe('payments', () => {
  test('shows providers, manual methods and when payments are taken', async ({ page }) => {
    const creds = await login(page)
    await openPayments(page, creds.store_id)

    await expect(page.getByRole('heading', { name: /^manual payment methods$/i })).toBeVisible()
    await expect(page.getByRole('heading', { name: /^payment capture$/i })).toBeVisible()
    // The page points merchants at limiting a method to where it fits.
    await expect(page.getByText(/offer each method where it fits/i)).toBeVisible()
    // Core ships one outside provider (Bogus) and seeds store credit, a
    // method the store handles itself.
    await expect(methodRow(page, 'Bogus')).toBeVisible()
    // It only simulates payments, and says so.
    await expect(methodRow(page, 'Bogus').getByText(/^test gateway$/i)).toBeVisible()
    await expect(methodRow(page, 'Store Credit')).toBeVisible()

    // Both settings moved off the store settings page.
    await page.goto(`/${creds.store_id}/settings/store`)
    await expect(page.getByRole('heading', { name: /^inventory$/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/when to charge customers/i)).toHaveCount(0)
    await expect(page.getByText(/tax by shipping address/i)).toHaveCount(0)
  })

  test('says so when payment methods fail to load, rather than listing none', async ({ page }) => {
    const creds = await login(page)
    const list = (url: URL) => url.pathname.endsWith('/api/v3/admin/payment_methods')
    await page.route(list, (route) => route.fulfill({ status: 500, json: { error: 'down' } }))

    await page.goto(PAYMENTS_PATH(creds.store_id))
    const retry = page.getByRole('button', { name: /^try again$/i })
    await expect(retry).toBeVisible({ timeout: 30_000 })
    await expect(page.getByRole('heading', { name: /^payment providers$/i })).toHaveCount(0)
    // The store's capture setting does not depend on the list.
    await expect(page.getByRole('heading', { name: /^payment capture$/i })).toBeVisible()

    await page.unroute(list)
    await retry.click()
    await expect(page.getByRole('heading', { name: /^payment providers$/i })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('outlines the form while a payment method loads', async ({ page }) => {
    const creds = await login(page)
    await openPayments(page, creds.store_id)

    let release = () => {}
    const held = new Promise<void>((resolve) => {
      release = resolve
    })
    await page.route(/\/api\/v3\/admin\/payment_methods\/pm_[^/?]+(\?|$)/, async (route) => {
      await held
      await route.continue()
    })
    await methodRow(page, 'Store Credit')
      .getByRole('button', { name: /^configure$/i })
      .click()

    const dialog = page.getByRole('dialog')
    await expect(dialog.getByRole('status')).toBeVisible()
    release()
    await expect(dialog.getByRole('status')).toHaveCount(0, { timeout: 15_000 })
    await expect(dialog.locator('#name')).toBeVisible()
  })

  test('sets up a provider from its row, keeping its secret on edit', async ({ page }) => {
    const creds = await login(page)
    await openPayments(page, creds.store_id)

    const name = `E2E Bogus ${Date.now()}`
    await methodRow(page, 'Bogus')
      .getByRole('button', { name: /^connect$/i })
      .click()
    await expect(page.getByRole('heading', { name: /^set up bogus$/i })).toBeVisible()

    await page.locator('#name').fill(name)
    await page.locator('#preference-dummy_key').fill('E2EPUBLIC')
    await page.locator('#preference-dummy_secret_key').fill('e2e-secret-9876')
    // An outside provider is connected; a manual method is created.
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^connect$/i })
      .click()

    // Set up, the provider's row carries the method's own name.
    const row = methodRow(page, name)
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(methodRow(page, 'Bogus')).toHaveCount(0)

    // A test gateway says so once, not also under its provider's name.
    await expect(row.getByText(/^test gateway$/i)).toBeVisible()
    await expect(row.getByText('Bogus', { exact: true })).toHaveCount(0)

    // Each provider's accounts share a card. A second simulated account has
    // nothing to tell apart, so a test gateway's card never offers one.
    const providerCard = page.locator('[data-provider="bogus"]')
    await expect(providerCard.locator(`[data-payment-method="${name}"]`)).toBeVisible()
    await expect(providerCard.getByRole('button', { name: /^add another/i })).toHaveCount(0)

    // The plain setting comes back as typed, the secret only as a mask.
    await row.getByRole('button', { name: /^configure$/i }).click()
    await expect(page.locator('#preference-dummy_key')).toHaveValue('E2EPUBLIC', {
      timeout: 15_000,
    })
    const secret = page.locator('#preference-dummy_secret_key')
    await expect(secret).toHaveText(/^•+9876$/)

    // Saving without touching the secret keeps it.
    const updated = `${name} (updated)`
    await page.locator('#name').fill(updated)
    await page.getByRole('button', { name: /^save$/i }).click()
    const updatedRow = methodRow(page, updated)
    await expect(updatedRow).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await updatedRow.getByRole('button', { name: /^configure$/i }).click()
    await expect(secret).toHaveText(/^•+9876$/, { timeout: 15_000 })

    // Deleting it from its sheet offers the provider for setup again.
    await deleteFromSheet(page)
    await expect(updatedRow).toHaveCount(0, { timeout: 15_000 })
    await expect(methodRow(page, 'Bogus')).toBeVisible()
  })

  test('warns when two accounts of a provider can be offered in the same market', async ({
    page,
  }) => {
    const creds = await login(page)
    const stamp = Date.now()
    const [first, second] = [`E2E Overlap ${stamp} A`, `E2E Overlap ${stamp} B`]
    const created: PaymentMethodRecord[] = []
    const warning = page
      .locator('[data-provider="bogus"]')
      .getByText(`${first} and ${second} can be offered in the same market`)

    try {
      for (const name of [first, second])
        created.push(
          await adminRequest<PaymentMethodRecord>(page, creds, 'post', '/payment_methods', {
            type: 'bogus',
            name,
            active: true,
            storefront_visible: true,
          }),
        )

      // Neither is limited to markets, so checkout would offer both everywhere.
      await openPayments(page, creds.store_id)
      await expect(warning).toBeVisible({ timeout: 15_000 })

      // Once checkout can no longer offer one of them, there is nothing to warn about.
      await adminRequest(page, creds, 'patch', `/payment_methods/${created[1].id}`, {
        active: false,
      })
      await page.reload()
      await expect(methodRow(page, second)).toBeVisible({ timeout: 15_000 })
      await expect(warning).toHaveCount(0)
    } finally {
      for (const method of created)
        await adminRequest(page, creds, 'delete', `/payment_methods/${method.id}`)
    }
  })

  test('adds a manual method, edits and deletes it', async ({ page }) => {
    const creds = await login(page)
    await openPayments(page, creds.store_id)

    const name = `E2E Check ${Date.now()}`
    const updated = `${name} (updated)`

    await page.getByRole('button', { name: /add manual method/i }).click()
    await expect(page.getByRole('heading', { name: /add payment method/i })).toBeVisible()
    // Only methods the store handles itself: outside providers are set up
    // from their rows.
    await page.locator('#type').click()
    await expect(page.getByRole('option', { name: 'Check' })).toBeVisible()
    await expect(page.getByRole('option', { name: 'Bogus' })).toHaveCount(0)
    await page.getByRole('option', { name: 'Check' }).click()
    await page.locator('#name').fill(name)
    await page.getByRole('button', { name: /create payment method/i }).click()

    const row = methodRow(page, name)
    await expect(row).toBeVisible({ timeout: 15_000 })

    await row.getByRole('button', { name: /^configure$/i }).click()
    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    await page.locator('#name').fill(updated)
    await page.getByRole('button', { name: /^save$/i }).click()
    const updatedRow = methodRow(page, updated)
    await expect(updatedRow).toBeVisible({ timeout: 15_000 })

    await updatedRow.getByRole('button', { name: /^configure$/i }).click()
    await expect(page.getByRole('heading', { name: updated })).toBeVisible({ timeout: 15_000 })
    await deleteFromSheet(page)
    await expect(updatedRow).toHaveCount(0, { timeout: 15_000 })
  })

  test('prefills a name no method uses, once every matching name has loaded', async ({ page }) => {
    const creds = await login(page)
    // Hold the lookup of names like the provider's, so the sheet opens first.
    let release: () => void = () => {}
    const released = new Promise<void>((resolve) => {
      release = resolve
    })
    await page.route(
      (url) =>
        url.pathname.endsWith('/api/v3/admin/payment_methods') &&
        url.searchParams.has('q[name_i_cont]'),
      async (route) => {
        await released
        // Two pages, so a name only the second one holds still counts.
        const page = Number(new URL(route.request().url()).searchParams.get('page') ?? 1)
        await route.fulfill({
          json: {
            data: [{ id: `pm_e2e${page}`, name: page === 1 ? 'Check' : 'check 2' }],
            meta: { page, pages: 2 },
          },
        })
      },
    )
    await openPayments(page, creds.store_id)

    await page.getByRole('button', { name: /add manual method/i }).click()
    await page.locator('#type').click()
    await page.getByRole('option', { name: 'Check' }).click()
    await expect(page.locator('#name')).toHaveValue('')

    release()
    await expect(page.locator('#name')).toHaveValue('Check 3')
  })

  test('adds checkout conditions to a payment method', async ({ page }) => {
    const creds = await login(page)
    const method = await seedCheck(page, creds, `E2E Conditions ${Date.now()}`)
    await openPayments(page, creds.store_id)

    const row = methodRow(page, method.name)
    await row.getByRole('button', { name: /^configure$/i }).click()
    await expect(page.getByText(/no conditions/i)).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /add condition/i }).click()
    await page.getByRole('menuitem', { name: 'Order total' }).click()
    await page.getByLabel('Minimum order total (USD)').fill('5000')

    await page.getByRole('button', { name: /add condition/i }).click()
    await page.getByRole('menuitem', { name: 'Company' }).click()

    // The store's markets are listed as soon as the picker opens, without typing.
    await page.getByRole('button', { name: /add condition/i }).click()
    await page.getByRole('menuitem', { name: 'Market' }).click()
    await page.getByPlaceholder('Search by name…').click()
    await expect(page.getByRole('option').first()).toBeVisible()
    await page.keyboard.press('Escape')
    await page.getByRole('button', { name: /^remove the market condition$/i }).click()

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('heading', { name: method.name })).toHaveCount(0, {
      timeout: 15_000,
    })

    // The list names each condition, so two accounts of one provider can be
    // told apart there, and a manual method is not labelled with its kind.
    await expect(row.getByText('Order total: from $5,000.00')).toBeVisible()
    // Each condition shows its record's icon in place of its kind's name.
    await expect(row.getByTitle('Order total: from $5,000.00').locator('svg')).toBeVisible()
    await expect(row.getByText('Company', { exact: true })).toBeVisible()
    await expect(row.getByText('Check', { exact: true })).toHaveCount(0)

    await page.reload()
    await row.getByRole('button', { name: /^configure$/i }).click()
    await expect(page.getByLabel('Minimum order total (USD)')).toHaveValue('5000.00', {
      timeout: 15_000,
    })
    // A condition is removed rather than switched off.
    await expect(page.getByRole('switch', { name: /turn company on or off/i })).toHaveCount(0)
    await page.getByRole('button', { name: /^remove the order total condition$/i }).click()

    // An admin-only method has no storefront checkout to set conditions for.
    await page.getByRole('switch', { name: /visible in storefront/i }).click()
    await expect(page.getByRole('dialog').getByText('Availability', { exact: true })).toHaveCount(0)
    await page.getByRole('switch', { name: /visible in storefront/i }).click()

    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('heading', { name: method.name })).toHaveCount(0, {
      timeout: 15_000,
    })

    const rules = await adminRequest<{ data: { type: string }[] }>(
      page,
      creds,
      'get',
      `/payment_methods/${method.id}/rules`,
    )
    expect(rules.data).toEqual([expect.objectContaining({ type: 'company_rule' })])
    await expect(row.getByText('Order total: from $5,000.00')).toHaveCount(0)

    await adminRequest(page, creds, 'delete', `/payment_methods/${method.id}`)
  })

  test('keeps a condition someone else added while the sheet was open', async ({ page }) => {
    const creds = await login(page)
    const method = await seedCheck(page, creds, `E2E Stale Conditions ${Date.now()}`)
    await openPayments(page, creds.store_id)

    await methodRow(page, method.name)
      .getByRole('button', { name: /^configure$/i })
      .click()
    await expect(page.getByText(/no conditions/i)).toBeVisible({ timeout: 15_000 })

    // Another admin saves a condition after this sheet loaded.
    await adminRequest(page, creds, 'post', `/payment_methods/${method.id}/rules`, {
      type: 'company_rule',
    })

    await page.getByRole('button', { name: /add condition/i }).click()
    await page.getByRole('menuitem', { name: 'Order total' }).click()
    await page.getByLabel('Minimum order total (USD)').fill('5000')
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(page.getByRole('alert')).toContainText(/someone else changed these conditions/i)
    const rules = await adminRequest<{ data: { type: string }[] }>(
      page,
      creds,
      'get',
      `/payment_methods/${method.id}/rules`,
    )
    expect(rules.data.map((rule) => rule.type)).toEqual(['company_rule'])

    await adminRequest(page, creds, 'delete', `/payment_methods/${method.id}`)
  })

  test('orders the methods checkout offers', async ({ page }) => {
    const creds = await login(page)
    const stamp = Date.now()
    const first = await seedCheck(page, creds, `E2E Order ${stamp} A`)
    const second = await seedCheck(page, creds, `E2E Order ${stamp} B`)

    try {
      await openPayments(page, creds.store_id)
      await page.getByRole('button', { name: /^checkout order$/i }).click()
      const sheet = page.getByRole('dialog')
      await expect(sheet.getByRole('heading', { name: /^checkout order$/i })).toBeVisible()

      const rowA = sheet.getByRole('listitem').filter({ hasText: first.name })
      const rowB = sheet.getByRole('listitem').filter({ hasText: second.name })
      await expect(rowB).toBeVisible({ timeout: 15_000 })

      // dnd-kit starts a drag only after the pointer moves 5px, so the move
      // is made in steps rather than one jump.
      const target = await rowA.boundingBox()
      if (!target) throw new Error('could not resolve the first row')
      await rowB.getByLabel(/drag to reorder/i).hover()
      await page.mouse.down()
      await page.mouse.move(target.x + target.width / 2, target.y - 4, { steps: 8 })
      await page.mouse.move(target.x + target.width / 2, target.y + 2, { steps: 4 })
      await page.mouse.up()

      await expect(async () => {
        const { data } = await adminRequest<{ data: PaymentMethodRecord[] }>(
          page,
          creds,
          'get',
          '/payment_methods?limit=100',
        )
        const position = (id: string) => data.find((method) => method.id === id)?.position ?? 0
        expect(position(second.id)).toBeLessThan(position(first.id))
      }).toPass({ timeout: 15_000 })
    } finally {
      await adminRequest(page, creds, 'delete', `/payment_methods/${first.id}`)
      await adminRequest(page, creds, 'delete', `/payment_methods/${second.id}`)
    }
  })

  test('saves when payments are taken', async ({ page }) => {
    const creds = await login(page)
    const store = await adminRequest<{ capture_method: string }>(page, creds, 'get', '/store')

    try {
      await openPayments(page, creds.store_id)
      const manually = page.getByRole('radio', { name: /^manually/i })
      await manually.click()
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/store settings updated/i)).toBeVisible({ timeout: 15_000 })
      await expect(page.getByRole('button', { name: /^save$/i })).toHaveCount(0)

      await page.reload()
      await expect(manually).toBeChecked({ timeout: 15_000 })
    } finally {
      await adminRequest(page, creds, 'patch', '/store', { capture_method: store.capture_method })
    }
  })

  test('switches tax to the billing address on the Taxes page', async ({ page }) => {
    const creds = await login(page)
    const store = await adminRequest<{ tax_using_ship_address: boolean }>(
      page,
      creds,
      'get',
      '/store',
    )

    try {
      await page.goto(`/${creds.store_id}/settings/taxes`)
      const toggle = page.getByRole('switch', { name: /tax by shipping address/i })
      await expect(toggle).toBeChecked({ checked: store.tax_using_ship_address, timeout: 15_000 })

      await toggle.click()
      await expect(page.getByText(/store settings updated/i)).toBeVisible({ timeout: 15_000 })

      await page.reload()
      await expect(toggle).toBeChecked({ checked: !store.tax_using_ship_address, timeout: 15_000 })
    } finally {
      await adminRequest(page, creds, 'patch', '/store', {
        tax_using_ship_address: store.tax_using_ship_address,
      })
    }
  })

  // An existing method: saving only a custom field leaves the method itself
  // untouched, so the shared fixture stays as it was.
  test('saves a custom field with the payment method', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'payment_method', async (label) => {
      const methods = await adminRequest<{ data: { id: string }[] }>(
        page,
        creds,
        'get',
        '/payment_methods?limit=1',
      )
      const url = `${PAYMENTS_PATH(creds.store_id)}?edit=${methods.data[0].id}`
      await page.goto(url)
      await saveCustomFieldInSheet(page, url, label, 'NET30')
    })
  })
})
