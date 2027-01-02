import { expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  deleteSeededRecords,
  type E2ELoginSession,
  gotoIndex,
  login,
  rowButton,
  seedRecord,
  translationsEditor,
} from './helpers'
import { PRODUCTS_PATH } from './products-helpers'

const DEFINITIONS_PATH = (storeId: string) => `/${storeId}/settings/custom-field-definitions`
const TRANSLATIONS_PATH = (storeId: string) => `/${storeId}/products/translations`

function seedDefinition(page: Page, session: E2ELoginSession, attrs: Record<string, unknown>) {
  return seedRecord(page, session, '/custom_field_definitions', {
    namespace: 'e2e',
    resource_type: 'product',
    storefront_visible: true,
    ...attrs,
  })
}

// The e2e store has a US (en) + Europe (de) market, so `de` is a non-default
// translation locale and the translations editor renders.
test.describe('custom field translations', () => {
  // Definitions are store-wide: one left behind adds a field to every product form.
  test.afterEach(async ({ page }) => {
    await deleteSeededRecords(page)
  })

  test('translates a choice field label and one of its choices in one save', async ({ page }) => {
    const session = await login(page)
    const suffix = Date.now()
    const label = `E2E Zone ${suffix}`
    await seedDefinition(page, session, {
      key: `zone_${suffix}`,
      label,
      field_type: 'choice',
      validations: {
        choices: [
          { value: 'north', label: 'North' },
          { value: 'south', label: 'South' },
        ],
      },
    })

    await gotoIndex(page, DEFINITIONS_PATH(session.store_id), /add custom field/i)
    await rowButton(page, label).click()
    await page.getByRole('button', { name: /manage translations/i }).click()

    const editor = translationsEditor(page)
    await expect(editor.getByText('Original', { exact: true })).toBeVisible({ timeout: 15_000 })
    await expect(editor.getByTestId('source-label')).toContainText(label)

    // Row 0 is the field's label; each choice is a row named by its own label.
    const labelDe = `Zone ${suffix}`
    await editor.getByLabel('label de').fill(labelDe)
    await editor.getByLabel('North de').fill('Nord')
    await editor.getByRole('button', { name: /^save translations$/i }).click()
    await expect(page.getByText(/translations saved/i)).toBeVisible({ timeout: 15_000 })

    await editor.getByRole('button', { name: /^close$/i }).click()
    await page.getByRole('button', { name: /manage translations/i }).click()
    const reopened = translationsEditor(page)
    await expect(reopened.getByLabel('label de')).toHaveValue(labelDe, { timeout: 15_000 })
    await expect(reopened.getByLabel('North de')).toHaveValue('Nord')
    await expect(reopened.getByLabel('South de')).toHaveValue('')
  })

  test('lists custom fields on the Translations page and opens their editor', async ({ page }) => {
    const session = await login(page)
    const suffix = Date.now()
    const label = `E2E Listed Field ${suffix}`
    await seedDefinition(page, session, {
      key: `listed_${suffix}`,
      label,
      field_type: 'short_text',
    })

    await gotoIndex(page, TRANSLATIONS_PATH(session.store_id), /^import$/i)
    await page
      .getByRole('combobox')
      .filter({ hasText: /^Products$/ })
      .click()
    await page.getByRole('option', { name: /^Custom fields$/ }).click()
    await page.getByRole('searchbox', { name: 'Search…' }).fill(label)
    await page.getByRole('button', { name: label }).click()

    const editor = translationsEditor(page)
    await expect(editor.getByTestId('source-label')).toContainText(label, { timeout: 15_000 })
  })

  test("translates a product's text field in the product's own translations editor", async ({
    page,
  }) => {
    const session = await login(page)
    const suffix = Date.now()
    const careLabel = `E2E Care ${suffix}`
    const internalLabel = `E2E Internal ${suffix}`
    const care = await seedDefinition(page, session, {
      key: `care_${suffix}`,
      label: careLabel,
      field_type: 'long_text',
    })
    const internal = await seedDefinition(page, session, {
      key: `internal_${suffix}`,
      label: internalLabel,
      field_type: 'short_text',
      storefront_visible: false,
    })
    const product = await seedRecord(page, session, '/products', {
      name: `E2E Field Translations ${suffix}`,
      status: 'active',
      price: '9.99',
    })
    for (const [definition, value] of [
      [care, 'Machine wash'],
      [internal, 'Supplier note'],
    ] as const) {
      await adminRequest(page, session, 'post', `/products/${product.id}/custom_fields`, {
        custom_field_definition_id: definition.id,
        value,
      })
    }

    await page.goto(`${PRODUCTS_PATH(session.store_id)}/${product.id}`)
    await page.getByRole('button', { name: /manage translations/i }).click()

    // The field shoppers see is a row under the product's own fields, named
    // by its label; the admin-only one is not offered.
    const editor = translationsEditor(page)
    await expect(editor.getByTestId(`source-${careLabel}`)).toContainText('Machine wash', {
      timeout: 15_000,
    })
    await expect(editor.getByText(internalLabel)).toHaveCount(0)

    await editor.getByLabel(`${careLabel} de`).fill('Maschinenwäsche')
    await editor.getByRole('button', { name: /^save translations$/i }).click()
    await expect(page.getByText(/translations saved/i)).toBeVisible({ timeout: 15_000 })

    await editor.getByRole('button', { name: /^close$/i }).click()
    await page.getByRole('button', { name: /manage translations/i }).click()
    await expect(translationsEditor(page).getByLabel(`${careLabel} de`)).toHaveValue(
      'Maschinenwäsche',
      { timeout: 15_000 },
    )
  })
})
