import { readFileSync } from 'node:fs'
import * as path from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, type Locator, type Page, test } from '@playwright/test'
import {
  addListFilter,
  adminRequest,
  createPlacedOrder,
  FIXTURE_LEDGER_PAYOUT_AMOUNT,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  login,
  SELLER_PANEL,
  sellerLogin,
} from './helpers'

const FIXTURES = path.join(path.dirname(fileURLToPath(import.meta.url)), 'fixtures')
const INVOICE_PDF = path.join(FIXTURES, 'test-invoice.pdf')
const OTHER_DOCUMENT = path.join(FIXTURES, 'test-image.png')

/** One of the order page's sections, by its title. */
function orderSection(page: Page, title: RegExp): Locator {
  return page
    .locator('[data-slot="section"]')
    .filter({ has: page.locator('[data-slot="section-title"]', { hasText: title }) })
}

/** The order's invoices and other documents share one section. */
function paperwork(page: Page): Locator {
  return orderSection(page, /^invoices and documents$/i)
}

/** Picks an item from the section's Add menu. */
async function add(page: Page, item: RegExp) {
  await paperwork(page).getByRole('button', { name: /^add$/i }).click()
  await page.getByRole('menuitem', { name: item }).click()
}

/** Picks the file and waits for the upload itself, not just the filename. */
async function attach(sheet: Locator, file: string) {
  await sheet.locator('input[type="file"]').setInputFiles(file)
  await expect(sheet.getByText(/uploading/i)).toBeHidden({ timeout: 30_000 })
}

/**
 * Uploads with the file, the type and the number. `total` is only filled where
 * the form asks for it up front: a credit note, or a payout's commission invoice.
 */
async function uploadInvoice(
  page: Page,
  { number, kind, total, card }: { number: string; kind?: RegExp; total?: string; card?: Locator },
) {
  if (card) await card.getByRole('button', { name: /upload invoice/i }).click()
  else await add(page, /^upload invoice$/i)
  const sheet = page.getByRole('dialog')
  await attach(sheet, INVOICE_PDF)
  if (kind) {
    await sheet.locator('#invoice-kind').click()
    await page.getByRole('option', { name: kind }).click()
  }
  await sheet.locator('#invoice-number').fill(number)
  if (total) await sheet.locator('#invoice-total').fill(total)
  await sheet.getByRole('button', { name: /^upload$/i }).click()
}

/** Turns the store's automatic invoice emails on or off from its settings page. */
async function setInvoiceEmails(page: Page, storeId: string, on: boolean) {
  await page.goto(`/${storeId}/settings/store`)
  const toggle = page.getByRole('switch', { name: /email new invoices to customers/i })
  await expect(toggle).toBeVisible({ timeout: 15_000 })
  if ((await toggle.isChecked()) === on) return

  await toggle.click()
  await page.getByRole('button', { name: /^save$/i }).click()
  await expect(page.getByText(/settings updated/i).first()).toBeVisible({ timeout: 15_000 })
}

test.describe('order documents', () => {
  // Emailing a customer is never a single click: the confirm names the address.
  test("asks before emailing an invoice, naming the customer's address", async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const number = `MAIL/${Date.now()}`

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await uploadInvoice(page, { number })
    const row = paperwork(page).getByTestId('record-item').filter({ hasText: number })
    await expect(row).toBeVisible({ timeout: 15_000 })

    await row.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /^send( again)?$/i }).click()
    const dialog = page.getByRole('dialog')
    await expect(
      dialog.getByRole('heading', {
        name: `Email invoice ${number} to ${FIXTURE_PROMO_CUSTOMER_EMAIL}?`,
      }),
    ).toBeVisible()
    await dialog.getByRole('button', { name: /^cancel$/i }).click()
    await expect(dialog).toBeHidden()

    await row.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /^send( again)?$/i }).click()
    await dialog.getByRole('button', { name: /^send$/i }).click()
    await expect(page.getByText(/^invoice sent$/i).first()).toBeVisible({ timeout: 15_000 })
  })

  test('uploads an invoice, lists it across the store, and deletes it while unsent', async ({
    page,
  }) => {
    // Several page loads: settings, the order, the store-wide list and back.
    test.slow()
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const number = `FV/${Date.now()}`

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(0)

    // The store emails new invoices by default, so turn that off first: an
    // invoice that has been sent can no longer be deleted.
    await setInvoiceEmails(page, session.store_id, false)

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await uploadInvoice(page, { number })

    const row = paperwork(page).getByTestId('record-item').filter({ hasText: number })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/^invoice$/i)).toBeVisible()

    // The store-wide list, for accountants.
    await page.goto(`/${session.store_id}/invoices`)
    await expect(page.getByRole('link', { name: number })).toBeVisible({ timeout: 15_000 })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await row.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /delete/i }).click()
    await expect(page.getByRole('heading', { name: /delete invoice\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(row).toBeHidden({ timeout: 15_000 })

    await setInvoiceEmails(page, session.store_id, true)
  })

  test('uploads an invoice with only its file, type and number', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const number = `FV/${Date.now()}`

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await add(page, /^upload invoice$/i)
    const sheet = page.getByRole('dialog')

    // The dates and totals wait under "More details".
    await expect(sheet.locator('#invoice-total')).toBeHidden()
    await expect(sheet.locator('#invoice-issued-on')).toBeHidden()
    await sheet.getByRole('button', { name: /more details/i }).click()
    await expect(sheet.locator('#invoice-total')).toBeVisible()
    await expect(sheet.locator('#invoice-issued-on')).toBeVisible()
    // An upload is dated today unless the date is changed here.
    await expect(sheet.getByText(/the issue date is today/i)).toBeVisible()
    await sheet.getByRole('button', { name: /more details/i }).click()
    await expect(sheet.locator('#invoice-total')).toBeHidden()

    await attach(sheet, INVOICE_PDF)
    await sheet.locator('#invoice-kind').click()
    await page.getByRole('option', { name: /^receipt$/i }).click()
    await sheet.locator('#invoice-number').fill(number)
    await sheet.getByRole('button', { name: /^upload$/i }).click()

    // The total comes from the order.
    const row = paperwork(page).getByTestId('record-item').filter({ hasText: number })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/^receipt$/i)).toBeVisible()
    await expect(row).toContainText(order.total)
  })

  test('uploads an invoice that replaces the receipt the buyer got', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const stamp = Date.now()

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    for (const [kind, number] of [
      [/^receipt$/i, `PAR/${stamp}`],
      [/^invoice$/i, `FV/${stamp}`],
    ] as const) {
      await add(page, /^upload invoice$/i)
      const sheet = page.getByRole('dialog')
      await attach(sheet, INVOICE_PDF)
      await sheet.locator('#invoice-kind').click()
      await page.getByRole('option', { name: kind }).click()
      await sheet.locator('#invoice-number').fill(number)
      if (number.startsWith('FV')) {
        await sheet.locator('#invoice-original').click()
        await page.getByRole('option', { name: `PAR/${stamp}` }).click()
      }
      await sheet.getByRole('button', { name: /^upload$/i }).click()
      await expect(sheet).toBeHidden({ timeout: 15_000 })
    }

    // The invoice names the receipt it replaces.
    const invoiceRow = paperwork(page)
      .getByTestId('record-item')
      .filter({ hasText: `FV/${stamp}` })
    await expect(invoiceRow).toContainText(`PAR/${stamp}`, { timeout: 15_000 })
  })

  test('generates an invoice from the order and lists it with its number', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(page.getByRole('heading', { name: /^invoices and documents$/i })).toBeVisible({
      timeout: 15_000,
    })

    await add(page, /^invoice$/i)

    // Numbered from the business entity's own series.
    const row = paperwork(page)
      .getByTestId('record-item')
      .filter({ hasText: /INV-\d{4}-\d+/ })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/^invoice$/i)).toBeVisible()
    await expect(row.getByText(/^generated$/i)).toBeVisible()
    await expect(row).toContainText(order.total)

    // An order has one invoice, and the server says so.
    await add(page, /^invoice$/i)
    await expect(page.getByText(/already has this document/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(1)
  })

  test('generates a credit note for part of an invoiced order', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    await add(page, /^invoice$/i)
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(1, { timeout: 15_000 })

    await add(page, /^credit note$/i)
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('button', { name: /^generate$/i }).click()
    await expect(dialog.getByText(/amount greater than zero/i)).toBeVisible()

    await dialog.locator('#credit-note-amount').fill('1.00')
    await dialog.getByRole('button', { name: /^generate$/i }).click()

    const row = paperwork(page)
      .getByTestId('record-item')
      .filter({ hasText: /CN-\d{4}-\d+/ })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/^credit note$/i)).toBeVisible()
    await expect(row).toContainText('1.00')
  })

  test('refuses a credit note against a receipt an invoice replaced', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    await add(page, /^receipt$/i)
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(1, { timeout: 15_000 })
    await add(page, /^invoice$/i)
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(2, { timeout: 15_000 })

    // The receipt no longer stands, so a correction goes through the invoice.
    const { data: invoices } = await adminRequest<{ data: { id: string; kind: string }[] }>(
      page,
      session,
      'get',
      `/orders/${order.id}/invoices`,
    )
    const receipt = invoices.find((invoice) => invoice.kind === 'receipt')
    const refused = await page.request.post(`/api/v3/admin/orders/${order.id}/invoices/generate`, {
      headers: {
        Authorization: `Bearer ${session.accessToken}`,
        'X-Spree-Store-Id': session.store_id,
      },
      data: { kind: 'credit_note', original_invoice_id: receipt?.id },
    })
    expect(refused.status()).toBe(422)

    // The dashboard's credit note corrects the invoice, for the order's whole total.
    await add(page, /^credit note$/i)
    const dialog = page.getByRole('dialog')
    await dialog.locator('#credit-note-amount').fill(order.total)
    await dialog.getByRole('button', { name: /^generate$/i }).click()
    const note = paperwork(page)
      .getByTestId('record-item')
      .filter({ hasText: /CN-\d{4}-\d+/ })
    await expect(note).toBeVisible({ timeout: 15_000 })
    await expect(note).toContainText(order.total)
  })

  test('shows what an e-invoicing integration recorded about an invoice', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const invoice = await adminRequest<{ id: string; number: string }>(
      page,
      session,
      'post',
      `/orders/${order.id}/invoices/generate`,
      { kind: 'invoice' },
    )
    await adminRequest(page, session, 'patch', `/invoices/${invoice.id}`, {
      external_references: { ksef: 'KSEF-0042' },
      metadata: { ksef_status: 'accepted' },
    })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    const row = paperwork(page).getByTestId('record-item').filter({ hasText: invoice.number })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await row.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /view metadata/i }).click()

    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText('KSEF-0042')).toBeVisible()
    await expect(sheet.getByText('ksef_status')).toBeVisible()
  })

  test('refuses a credit note with a positive total', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    await uploadInvoice(page, { number: `CN/${Date.now()}`, kind: /credit note/i, total: '10.00' })

    await expect(page.getByRole('dialog').getByText(/zero or negative/i)).toBeVisible()
  })

  test('refuses a credit note giving back more than the receipt it corrects', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const stamp = Date.now()

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await uploadInvoice(page, { number: `PAR/${stamp}`, kind: /^receipt$/i })
    await expect(page.getByRole('dialog')).toBeHidden({ timeout: 15_000 })

    await add(page, /^upload invoice$/i)
    const sheet = page.getByRole('dialog')
    await attach(sheet, INVOICE_PDF)
    await sheet.locator('#invoice-kind').click()
    await page.getByRole('option', { name: /credit note/i }).click()
    await sheet.locator('#invoice-number').fill(`CN/${stamp}`)
    await sheet.locator('#invoice-total').fill('-100000.00')
    await sheet.locator('#invoice-original').click()
    await page.getByRole('option', { name: `PAR/${stamp}` }).click()
    await sheet.getByRole('button', { name: /^upload$/i }).click()

    // The refusal shows in the form summary and under Total; check the field.
    await expect(
      sheet
        .locator('[data-slot="field-error"]')
        .filter({ hasText: /more than what is left to credit/i }),
    ).toBeVisible({ timeout: 15_000 })
  })

  test('adds another document and shows it to the customer', async ({ page }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const label = `Specification ${Date.now()}`

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await add(page, /^upload document$/i)
    const sheet = page.getByRole('dialog')
    await sheet.locator('#document-label').fill(label)
    await attach(sheet, OTHER_DOCUMENT)
    await sheet.getByRole('button', { name: /^upload$/i }).click()

    const row = paperwork(page).getByTestId('record-item').filter({ hasText: label })
    await expect(row.getByText(/^internal$/i)).toBeVisible({ timeout: 15_000 })

    await row.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /show to customer/i }).click()
    await expect(row.getByText(/visible to customer/i)).toBeVisible({ timeout: 15_000 })
  })

  test('lists a paid order missing an invoice until one is uploaded', async ({ page }) => {
    const session = await login(page)
    const lastName = `Invoiceless${Date.now()}`
    const order = await createPlacedOrder(page, session.accessToken, { ship: false, lastName })

    await page.goto(`/${session.store_id}/orders`)
    await addListFilter(page, /^missing invoice$/i, /missing an invoice/i)
    await page
      .getByPlaceholder(/search/i)
      .first()
      .fill(order.number)
    await expect(page.getByRole('link', { name: order.number })).toBeVisible({ timeout: 15_000 })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await uploadInvoice(page, { number: `FV/${Date.now()}` })
    await expect(paperwork(page).getByTestId('record-item')).toHaveCount(1, { timeout: 15_000 })

    await page.goto(`/${session.store_id}/orders`)
    await addListFilter(page, /^missing invoice$/i, /missing an invoice/i)
    await page
      .getByPlaceholder(/search/i)
      .first()
      .fill(order.number)
    await expect(page.getByRole('link', { name: order.number })).toBeHidden({ timeout: 15_000 })
  })
})

test.describe('invoice settings', () => {
  test('turns automatic invoice issuing on from the store settings', async ({ page }) => {
    const session = await login(page)
    await page.goto(`/${session.store_id}/settings/store`)
    const toggle = page.getByRole('switch', { name: /issue invoices automatically/i })
    await expect(toggle).toBeVisible({ timeout: 15_000 })
    await expect(toggle).not.toBeChecked()

    try {
      await toggle.click()
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/settings updated/i).first()).toBeVisible({ timeout: 15_000 })

      await page.reload()
      await expect(toggle).toBeChecked({ timeout: 15_000 })
    } finally {
      // Left on, every order the other specs pay would get a receipt.
      await adminRequest(page, session, 'patch', '/store', { auto_issue_invoices: false })
    }
  })
})

test.describe('commission invoices', () => {
  test('uploads the commission invoice for a seller payout', async ({ page }) => {
    const session = await login(page)
    await page.goto(`/${session.store_id}/sellers/payouts`)
    const row = page
      .getByRole('row')
      .filter({ hasText: `$${Number(FIXTURE_LEDGER_PAYOUT_AMOUNT).toFixed(2)}` })
    await row.locator('[data-payout-id]').first().click()

    const card = page.locator('[data-slot="card"]').filter({
      has: page.locator('[data-slot="card-title"]', { hasText: /commission invoices/i }),
    })
    await expect(card).toBeVisible({ timeout: 15_000 })

    // No order dates a commission invoice, so the form says an upload is dated today.
    await card.getByRole('button', { name: /upload invoice/i }).click()
    const sheet = page.getByRole('dialog')
    await sheet.getByRole('button', { name: /more details/i }).click()
    await expect(sheet.getByText(/the issue date is today/i)).toBeVisible()
    // Not the order form's help: a payout has no order to take totals from.
    await expect(sheet.getByText(/come from the order/i)).toHaveCount(0)
    await page.keyboard.press('Escape')
    await expect(sheet).toBeHidden()

    const number = `COM/${Date.now()}`
    await uploadInvoice(page, { number, total: '12.30', card })
    await expect(card.getByRole('button', { name: number })).toBeVisible({ timeout: 15_000 })

    // Listed as a table row, with its type and total beside the number.
    const invoiceRow = card.locator('tbody tr').filter({ hasText: number })
    await expect(invoiceRow.getByText(/^invoice$/i)).toBeVisible()
    await expect(invoiceRow).toContainText('12.30')
  })
})

test.describe('seller panel — invoices', () => {
  test("uploads an invoice to the seller's own order", async ({ page }) => {
    await sellerLogin(page)
    await page
      .getByRole('link', { name: /^orders$/i })
      .first()
      .click()
    const order = page.getByRole('button', { name: /^#R\d+/ }).first()
    await expect(order).toBeVisible({ timeout: 15_000 })
    await order.click()
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })

    const number = `S/${Date.now()}`
    await uploadInvoice(page, { number })

    const row = paperwork(page).getByTestId('record-item').filter({ hasText: number })
    await expect(row).toBeVisible({ timeout: 15_000 })
  })

  test('exports the invoices list', async ({ page }) => {
    test.setTimeout(120_000)
    const home = await sellerLogin(page)
    await page.goto(`${home}/orders`)
    await page
      .getByRole('button', { name: /^#R\d+/ })
      .first()
      .click({ timeout: 15_000 })
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    const number = `S/${Date.now()}`
    await uploadInvoice(page, { number })
    await expect(
      paperwork(page).getByTestId('record-item').filter({ hasText: number }),
    ).toBeVisible({ timeout: 15_000 })

    await page.goto(`${home}/invoices`)
    await page.getByRole('button', { name: /^export$/i }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByText('All records', { exact: true }).click()
    const download = page.waitForEvent('download', { timeout: 90_000 })
    await dialog.getByRole('button', { name: /^export$/i }).click()
    const body = readFileSync((await (await download).path()) as string, 'utf8')
    expect(body).toContain(number)
  })

  test('shows the Documents card on an order and the Invoices list', async ({ page }) => {
    await sellerLogin(page)

    await page
      .getByRole('link', { name: /^orders$/i })
      .first()
      .click()
    const order = page.getByRole('button', { name: /^#R\d+/ }).first()
    await expect(order).toBeVisible({ timeout: 15_000 })
    await order.click()
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    await paperwork(page).getByRole('button', { name: /^add$/i }).click()
    await expect(page.getByRole('menuitem', { name: /^upload invoice$/i })).toBeVisible()
    // Only the marketplace has Spree generate invoices; a seller uploads theirs.
    await expect(page.getByRole('menuitem', { name: /^receipt$/i })).toHaveCount(0)
    await page.keyboard.press('Escape')

    await page.goto(SELLER_PANEL)
    await page
      .getByRole('link', { name: /^invoices$/i })
      .first()
      .click()
    await expect(page.getByRole('heading', { name: /^invoices$/i, level: 1 })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('offers to send an invoice again only while the store emails buyers', async ({ page }) => {
    const home = await sellerLogin(page)
    await page
      .getByRole('link', { name: /^orders$/i })
      .first()
      .click()
    const sellerOrder = page.getByRole('button', { name: /^#R\d+/ }).first()
    await expect(sellerOrder).toBeVisible({ timeout: 15_000 })
    await sellerOrder.click()
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    const orderId = page.url().match(/or_[A-Za-z0-9]+/)?.[0]
    expect(orderId).toBeTruthy()

    const number = `S/${Date.now()}`
    await uploadInvoice(page, { number })
    const row = paperwork(page).getByTestId('record-item').filter({ hasText: number })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await row.getByRole('button', { name: /actions/i }).click()
    await expect(page.getByRole('menuitem', { name: /^send( again)?$/i })).toBeVisible()
    await page.keyboard.press('Escape')

    const session = await login(page)
    try {
      await adminRequest(page, session, 'patch', '/store', {
        send_consumer_transactional_emails: false,
      })

      await sellerLogin(page)
      await page.goto(`${home}/orders/${orderId}`)
      await expect(row).toBeVisible({ timeout: 15_000 })
      await row.getByRole('button', { name: /actions/i }).click()
      await expect(page.getByRole('menuitem', { name: /download/i })).toBeVisible()
      await expect(page.getByRole('menuitem', { name: /^send( again)?$/i })).toHaveCount(0)
    } finally {
      await adminRequest(page, session, 'patch', '/store', {
        send_consumer_transactional_emails: true,
      })
    }
  })

  test("offers no changes to a document the seller's team did not upload", async ({ page }) => {
    await sellerLogin(page)
    await page
      .getByRole('link', { name: /^orders$/i })
      .first()
      .click()
    const sellerOrder = page.getByRole('button', { name: /^#R\d+/ }).first()
    await expect(sellerOrder).toBeVisible({ timeout: 15_000 })
    await sellerOrder.click()
    await expect(paperwork(page)).toBeVisible({ timeout: 15_000 })
    const orderId = page.url().match(/or_[A-Za-z0-9]+/)?.[0]
    expect(orderId).toBeTruthy()

    // The operator adds a document to the seller's order.
    const session = await login(page)
    const label = `Operator note ${Date.now()}`
    await page.goto(`/${session.store_id}/orders/${orderId}`)
    await add(page, /^upload document$/i)
    const sheet = page.getByRole('dialog')
    await sheet.locator('#document-label').fill(label)
    await attach(sheet, OTHER_DOCUMENT)
    await sheet.getByRole('button', { name: /^upload$/i }).click()
    await expect(paperwork(page).getByTestId('record-item').filter({ hasText: label })).toBeVisible(
      {
        timeout: 15_000,
      },
    )

    // The seller can download it, but neither hide nor delete it.
    const home = await sellerLogin(page)
    await page.goto(`${home}/orders/${orderId}`)
    const row = paperwork(page).getByTestId('record-item').filter({ hasText: label })
    await expect(row).toBeVisible({ timeout: 15_000 })
    await row.getByRole('button', { name: /actions/i }).click()
    await expect(page.getByRole('menuitem', { name: /download/i })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: /^delete$/i })).toHaveCount(0)
    await expect(page.getByRole('menuitem', { name: /to customer/i })).toHaveCount(0)
  })
})
