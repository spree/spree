import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  deleteSeededRecords,
  FIXTURE_LEDGER_SELLER,
  FIXTURE_SELLER_USER_EMAIL,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  SELLER_PANEL,
  saveCustomFieldInRecordSheet,
  saveCustomFieldInSheet,
  seedRecord,
  sellerApiHeaders,
  withCustomFieldDefinition,
  withSellerOptionAdditions,
} from './helpers'

const OPTIONS_PATH = (storeId: string) => `/${storeId}/products/options`
const CTA = /add option type/i

async function createOptionType(
  page: Page,
  attrs: { internalName: string; label: string; values?: Array<{ name: string; label: string }> },
) {
  await page.getByRole('button', { name: /add option type/i }).click()
  await expect(page.getByRole('heading', { name: /create option type/i })).toBeVisible()

  // Use `#label` / `#name` directly — row-level option-value inputs also
  // expose accessible names of "Label" / "Internal name", and `getByLabel`'s
  // strict mode rejects ambiguous matches once a value row exists.
  await page.locator('#label').fill(attrs.label)
  await page.locator('#name').fill(attrs.internalName)

  for (const [i, value] of (attrs.values ?? []).entries()) {
    await page.getByRole('button', { name: /add option value/i }).click()
    const row = page
      .locator('tbody tr')
      .filter({ has: page.getByLabel('Internal name') })
      .nth(i)
    await row.getByLabel('Internal name').fill(value.name)
    await row.getByLabel('Label').fill(value.label)
  }

  // The sheet's plugin slot, filled by src/testing/slot-probes.tsx.
  await expect(page.getByText('Slot probe: option_type.form_fields (new)')).toBeVisible()
  await page.getByRole('button', { name: /create option type/i }).click()
}

test.describe('option types', () => {
  test.afterEach(async ({ page }) => {
    await deleteSeededRecords(page)
  })

  // The save replaces the whole value list, so a value a seller adds while
  // the sheet is open must not be lost to the list the sheet loaded. The
  // ledger seller is approved, as a seller must be to add.
  test('keeps a value a seller added while the sheet was open, and names the seller', async ({
    page,
  }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const optionType = await seedRecord(page, creds, '/option_types', {
      name: `e2e-shared-colour-${suffix}`,
      label: `E2E Shared Colour ${suffix}`,
      option_values: [{ name: 'red', label: 'Red' }],
    })

    await page.goto(`${OPTIONS_PATH(creds.store_id)}?edit=${optionType.id}`)
    const sheet = page.getByRole('dialog')
    const labelField = sheet.locator('#label')
    await expect(labelField).toHaveValue(`E2E Shared Colour ${suffix}`, { timeout: 15_000 })

    await withSellerOptionAdditions(page, 'values', async () => {
      const added = await page.request.post(
        `${SELLER_PANEL}/api/v3/seller/option_types/${optionType.id}/option_values`,
        {
          headers: await sellerApiHeaders(page, FIXTURE_SELLER_USER_EMAIL),
          data: { label: 'Teal' },
        },
      )
      expect(added.status(), await added.text()).toBe(201)
    })

    await labelField.fill(`E2E Shared Colour Renamed ${suffix}`)
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(sheet).toBeHidden({ timeout: 15_000 })

    await page.goto(`${OPTIONS_PATH(creds.store_id)}?edit=${optionType.id}`)
    const values = sheet.locator('tbody').getByLabel('Label', { exact: true })
    await expect(values).toHaveCount(2, { timeout: 15_000 })
    await expect(values.nth(1)).toHaveValue('Teal')
    await expect(sheet.getByText(`Added by ${FIXTURE_LEDGER_SELLER}`)).toBeVisible()
  })

  // A value a variant uses is renamed, never removed.
  test('refuses to remove a value a variant uses', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const optionType = await seedRecord<{ id: string; name: string }>(
      page,
      creds,
      '/option_types',
      {
        name: `e2e-in-use-${suffix}`,
        label: `E2E In Use ${suffix}`,
        option_values: [
          { name: 'small', label: 'Small' },
          { name: 'large', label: 'Large' },
        ],
      },
    )
    const product = await adminRequest<{ id: string }>(page, creds, 'post', '/products', {
      name: `E2E In Use Lamp ${suffix}`,
      variants: [{ options: [{ name: optionType.name, value: 'small' }] }],
    })

    try {
      await page.goto(`${OPTIONS_PATH(creds.store_id)}?edit=${optionType.id}`)
      const sheet = page.getByRole('dialog')
      const values = sheet.locator('tbody').getByLabel('Label', { exact: true })
      await expect(values.first()).toHaveValue('Small', { timeout: 15_000 })
      await sheet
        .getByRole('button', { name: /remove value/i })
        .first()
        .click()
      await expect(values).toHaveCount(1)
      await sheet.getByRole('button', { name: /^save$/i }).click()

      await expect(sheet.getByText(/variants use them/i)).toBeVisible({ timeout: 15_000 })
      await expect(sheet).toBeVisible()
    } finally {
      await adminRequest(page, creds, 'delete', `/products/${product.id}`).catch(() => undefined)
    }
  })

  test('lists option types', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, OPTIONS_PATH(creds.store_id), CTA)
  })

  test('creates a new option type with option values', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, OPTIONS_PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const internalName = `e2e-size-${suffix}`
    const label = `E2E Size ${suffix}`

    await createOptionType(page, {
      internalName,
      label,
      values: [
        { name: 'small', label: 'Small' },
        { name: 'medium', label: 'Medium' },
      ],
    })

    await expect(rowButton(page, internalName)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(label)).toBeVisible()
  })

  test('edits an option type with option values', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, OPTIONS_PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const internalName = `e2e-edit-${suffix}`
    const originalLabel = `E2E Edit ${suffix}`
    const updatedLabel = `${originalLabel} (updated)`

    await createOptionType(page, {
      internalName,
      label: originalLabel,
      values: [{ name: 'one', label: 'One' }],
    })
    await expect(rowButton(page, internalName)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, internalName).click()
    await expect(page.getByRole('heading', { name: internalName })).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('#label')).toHaveValue(originalLabel)

    await page.locator('#label').fill(updatedLabel)

    await page.getByRole('button', { name: /add option value/i }).click()
    const secondRow = page
      .locator('tbody tr')
      .filter({ has: page.getByLabel('Internal name') })
      .nth(1)
    await secondRow.getByLabel('Internal name').fill('two')
    await secondRow.getByLabel('Label').fill('Two')

    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(page.getByText(updatedLabel)).toBeVisible({ timeout: 15_000 })
  })

  test('deletes an option type', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, OPTIONS_PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const internalName = `e2e-delete-${suffix}`
    const label = `E2E Delete ${suffix}`

    await createOptionType(page, { internalName, label })
    await expect(rowButton(page, internalName)).toBeVisible({ timeout: 15_000 })

    // Delete now lives on the row-action kebab.
    await openRowMenu(page, internalName)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete option type\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, internalName)).toHaveCount(0, { timeout: 15_000 })
  })

  // A value's custom fields are a record of their own: they open beside the
  // sheet and save on their own.
  test('records a custom field on an option value', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'option_value', async (label) => {
      const optionType = await adminRequest<{ id: string }>(page, creds, 'post', '/option_types', {
        name: `e2e-value-field-${Date.now()}`,
        label: 'E2E Value Field Option',
        option_values: [{ name: 'oak', label: 'Oak' }],
      })
      await page.goto(`${OPTIONS_PATH(creds.store_id)}?edit=${optionType.id}`)

      await saveCustomFieldInRecordSheet(
        page,
        () => page.getByRole('button', { name: /^custom fields$/i }).click({ timeout: 15_000 }),
        label,
        'FSC certified',
      )
    })
  })

  test('saves a custom field with the option type', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'option_type', async (label) => {
      const optionType = await adminRequest<{ id: string }>(page, creds, 'post', '/option_types', {
        name: `e2e-custom-field-${Date.now()}`,
        label: 'E2E Custom Field Option',
      })
      const url = `${OPTIONS_PATH(creds.store_id)}?edit=${optionType.id}`
      await page.goto(url)
      await saveCustomFieldInSheet(page, url, label, 'Swatch')
    })
  })
})
