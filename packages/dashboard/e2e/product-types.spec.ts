import { expect, test } from '@playwright/test'
import {
  adminRequest,
  FIXTURE_PROMO_TAXON,
  gotoIndex,
  login,
  saveCustomFieldInSheet,
  withCustomFieldDefinition,
} from './helpers'

const PATH = (storeId: string) => `/${storeId}/settings/product-types`
const CTA = /add product type/i

test.describe('product types', () => {
  test('lists product types', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)
  })

  test('creates a product type', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const name = `E2E Collectable ${Date.now()}`

    await page.getByRole('button', { name: CTA }).click()
    await expect(page.getByRole('heading', { name: /new product type/i })).toBeVisible()

    await page.locator('#name').fill(name)
    // The sheet's plugin slot, filled by src/testing/slot-probes.tsx.
    await expect(page.getByText('Slot probe: product_type.form_fields (new)')).toBeVisible()
    await page.getByRole('button', { name: /create product type/i }).click()

    await expect(page.getByText(name)).toBeVisible({ timeout: 15_000 })
  })

  test('closes the sheet on Escape from a category picker holding a choice', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    const heading = page.getByRole('heading', { name: /new product type/i })
    await expect(heading).toBeVisible()

    const categoriesField = page
      .getByRole('dialog')
      .locator('[data-slot="field"]')
      .filter({ has: page.getByText('Categories', { exact: true }) })
    const search = categoriesField.getByRole('combobox')
    await search.fill(FIXTURE_PROMO_TAXON)
    await page
      .getByRole('option', { name: new RegExp(FIXTURE_PROMO_TAXON, 'i') })
      .first()
      .click()
    await expect(categoriesField.locator('[data-slot="combobox-chip"]')).toHaveCount(1)
    await expect(page.getByRole('listbox')).toBeHidden()
    await expect(search).toBeFocused()

    await page.keyboard.press('Escape')
    await expect(heading).toBeHidden()
  })

  test('rejects a product type with no name', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await page.getByRole('button', { name: /create product type/i }).click()

    // Client-side validation keeps the sheet open with an error.
    await expect(page.getByRole('heading', { name: /new product type/i })).toBeVisible()
  })

  test('saves a custom field with the product type', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'product_type', async (label) => {
      const productType = await adminRequest<{ id: string }>(
        page,
        creds,
        'post',
        '/product_types',
        {
          name: `E2E Custom Field Type ${Date.now()}`,
        },
      )
      const url = `${PATH(creds.store_id)}?edit=${productType.id}`
      await page.goto(url)
      await saveCustomFieldInSheet(page, url, label, 'Apparel')
    })
  })
})

test.describe('product type fields customers fill in', () => {
  test('lists line item fields apart from the product fields and saves them', async ({ page }) => {
    const creds = await login(page)
    const label = `E2E Gift note ${Date.now()}`
    const definition = await adminRequest<{ id: string }>(
      page,
      creds,
      'post',
      '/custom_field_definitions',
      {
        namespace: 'e2e',
        key: `gift_note_${Date.now()}`,
        label,
        field_type: 'short_text',
        resource_type: 'line_item',
        storefront_visible: true,
        storefront_writable: true,
      },
    )

    const productType = await adminRequest<{ id: string }>(page, creds, 'post', '/product_types', {
      name: `E2E Personalized ${Date.now()}`,
    })

    try {
      const url = `${PATH(creds.store_id)}?edit=${productType.id}`
      await page.goto(url)

      const sheet = page.getByRole('dialog')
      const list = sheet
        .locator('[data-slot="field"]')
        .filter({ has: page.getByText('Customers fill in when buying', { exact: true }) })
      await expect(list).toBeVisible({ timeout: 15_000 })
      // Offered only in the second list, never among the product's own fields.
      const productList = sheet
        .locator('[data-slot="field"]')
        .filter({ has: page.getByText('Custom fields', { exact: true }) })
      await expect(productList.getByRole('button', { name: label })).toHaveCount(0)

      await list.getByRole('button', { name: label }).click()
      await list.getByRole('checkbox', { name: 'Required' }).click()
      await sheet.getByRole('button', { name: /^save$/i }).click()
      await expect(sheet).toBeHidden({ timeout: 15_000 })

      const saved = await adminRequest<{
        custom_field_definitions: Array<{ id: string; resource_type: string; required: boolean }>
      }>(page, creds, 'get', `/product_types/${productType.id}`)
      expect(saved.custom_field_definitions).toContainEqual(
        expect.objectContaining({ id: definition.id, resource_type: 'line_item', required: true }),
      )

      await page.goto(url)
      await expect(list.getByText(label)).toBeVisible({ timeout: 15_000 })
    } finally {
      await adminRequest(page, creds, 'delete', `/product_types/${productType.id}`)
      await adminRequest(page, creds, 'delete', `/custom_field_definitions/${definition.id}`)
    }
  })
})
