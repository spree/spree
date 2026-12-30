import { expect, type Page, test } from '@playwright/test'
import {
  type E2ELoginSession,
  expandCustomFieldsCard,
  fillCustomFieldKey,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
} from './helpers'

const PATH = (storeId: string) => `/${storeId}/settings/custom-field-definitions`
const CTA = /add custom field/i

async function createDefinition(
  page: Page,
  attrs: { label: string; key?: string; namespace?: string; appliesTo?: RegExp },
) {
  await page.getByRole('button', { name: CTA }).click()
  await expect(page.getByRole('heading', { name: /add custom field/i })).toBeVisible()

  if (attrs.appliesTo) {
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: attrs.appliesTo }).click()
  }
  await page.getByLabel(/^label$/i).fill(attrs.label)
  if (attrs.key) await fillCustomFieldKey(page, attrs.key)
  if (attrs.namespace) {
    await page.getByLabel(/^namespace$/i).fill(attrs.namespace)
  }
  await page.getByRole('button', { name: /create custom field/i }).click()
}

// Removes a definition by key through the Admin API, throwing when it cannot.
async function deleteDefinition(page: Page, creds: E2ELoginSession, key: string) {
  const headers = {
    'X-Spree-Store-Id': creds.store_id,
    Authorization: `Bearer ${creds.accessToken}`,
  }
  const list = await page.request.get('/api/v3/admin/custom_field_definitions?limit=100', {
    headers,
  })
  if (!list.ok()) throw new Error(`Could not list custom field definitions: ${list.status()}`)
  const { data } = (await list.json()) as { data: { id: string; key: string }[] }
  const definition = data.find((d) => d.key === key)
  if (!definition) return

  const res = await page.request.delete(`/api/v3/admin/custom_field_definitions/${definition.id}`, {
    headers,
  })
  if (!res.ok()) throw new Error(`Could not delete custom field ${key}: ${res.status()}`)
}

test.describe('custom field definitions', () => {
  test('lists custom field definitions', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)
  })

  test('creates a field from its label alone, and makes the key from it', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Field ${suffix}`

    await createDefinition(page, { label })
    await expect(rowButton(page, label)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByText(`custom.e2e_field_${suffix}`)).toBeVisible()
  })

  test('edits a definition', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const original = `E2E Edit Field ${suffix}`
    const updated = `${original} (updated)`
    const key = `edit_${suffix}`

    await createDefinition(page, { label: original, key })
    await expect(rowButton(page, original)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, original).click()
    await expect(page.getByRole('heading', { name: original })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByLabel(/^label$/i)).toHaveValue(original)

    // Resource type + field type pickers must be disabled in edit mode —
    // changing either would orphan or misinterpret stored values.
    await expect(page.getByLabel(/^applies to$/i)).toBeDisabled()
    await expect(page.getByLabel(/^type$/i)).toBeDisabled()

    await page.getByLabel(/^label$/i).fill(updated)
    await page.getByRole('button', { name: /^save$/i }).click()

    await expect(rowButton(page, updated)).toBeVisible({ timeout: 15_000 })
  })

  test('lets customers fill in an order field, only while it is visible on the storefront', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Checkout Field ${suffix}`

    await page.getByRole('button', { name: CTA }).click()
    // A product field has no shopper input.
    await expect(page.getByRole('switch', { name: /customers fill this in/i })).toHaveCount(0)

    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^orders$/i }).click()
    const writable = page.getByRole('switch', { name: /customers fill this in/i })
    await expect(writable).toBeDisabled()

    const visible = page.getByRole('switch', { name: /visible on storefront/i })
    await visible.click()
    await writable.click()
    await expect(writable).toBeChecked()
    // Hiding the field from the storefront takes shopper input away with it.
    await visible.click()
    await expect(writable).not.toBeChecked()
    await visible.click()
    await writable.click()

    await page.getByLabel(/^label$/i).fill(label)
    await fillCustomFieldKey(page, `checkout_${suffix}`)
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, label)).toBeVisible({ timeout: 15_000 })

    await rowButton(page, label).click()
    await expect(page.getByRole('heading', { name: label })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('switch', { name: /customers fill this in/i })).toBeChecked()
  })

  test('lets customers fill in a company field when they register a company', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Company Field ${suffix}`

    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^companies$/i }).click()
    await expect(page.getByText(/asked when a customer registers a company/i)).toBeVisible()

    await page.getByRole('switch', { name: /visible on storefront/i }).click()
    await page.getByRole('switch', { name: /customers fill this in/i }).click()
    await page.getByLabel(/^label$/i).fill(label)
    await fillCustomFieldKey(page, `company_${suffix}`)
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, label)).toBeVisible({ timeout: 15_000 })
  })

  test('deletes a definition', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Delete Field ${suffix}`
    const key = `delete_${suffix}`

    await createDefinition(page, { label, key })
    await expect(rowButton(page, label)).toBeVisible({ timeout: 15_000 })

    await openRowMenu(page, label)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete custom field\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, label)).toHaveCount(0, { timeout: 15_000 })
  })

  // Resource types travel as short names (`category`), both in the picker and
  // in the filter each record's custom fields card loads its definitions by.
  test('a definition for categories is offered on a category and keeps its value', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Aisle ${suffix}`
    await createDefinition(page, { label, key: `aisle_${suffix}`, appliesTo: /^categories$/i })
    await expect(
      page
        .getByRole('row')
        .filter({ has: rowButton(page, label) })
        .getByText(/^categories$/i),
    ).toBeVisible({ timeout: 15_000 })

    await page.goto(`/${creds.store_id}/products/categories/new`)
    await page.locator('#category-name').fill(`E2E CF Category ${suffix}`)
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page).toHaveURL(/\/products\/categories\/(?!new(?:\?|$))/, { timeout: 15_000 })

    const customFields = page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
    const input = customFields.getByLabel(new RegExp(`^${label}$`, 'i'))
    await expect(input).toBeVisible({ timeout: 15_000 })
    await input.fill('Aisle 7')
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })

    await page.reload()
    await expect(customFields.getByLabel(new RegExp(`^${label}$`, 'i'))).toHaveValue('Aisle 7', {
      timeout: 15_000,
    })
  })
  test('a required category field stops the category from saving while it is blank', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Required Aisle ${suffix}`
    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^categories$/i }).click()
    await page.getByLabel(/^label$/i).fill(label)
    await fillCustomFieldKey(page, `required_aisle_${suffix}`)
    await page.getByRole('switch', { name: /^required$/i }).click()

    // A required category field left behind blocks every later category save,
    // in this file's retries and in other spec files, so it goes either way.
    let passed = false
    try {
      await page.getByRole('button', { name: /create custom field/i }).click()
      await expect(rowButton(page, label)).toBeVisible({ timeout: 15_000 })

      const name = `E2E Required CF Category ${suffix}`
      await page.goto(`/${creds.store_id}/products/categories/new`)
      await page.locator('#category-name').fill(name)
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page).toHaveURL(/\/products\/categories\/(?!new(?:\?|$))/, { timeout: 15_000 })

      await page.locator('#category-name').fill(`${name} (renamed)`)
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/fix these custom fields before saving/i)).toBeVisible()

      const customFields = page
        .locator('[data-slot="card"]')
        .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
      await expect(customFields.getByText(/^enter a value$/i)).toBeVisible()
      await customFields.getByLabel(new RegExp(`^${label}`, 'i')).fill('Aisle 9')
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByRole('button', { name: /^save$/i })).toBeDisabled({ timeout: 15_000 })

      await page.reload()
      await expect(customFields.getByLabel(new RegExp(`^${label}`, 'i'))).toHaveValue('Aisle 9', {
        timeout: 15_000,
      })
      passed = true
    } finally {
      // A failed cleanup is reported, but never in place of the test's own failure.
      const cleanup = deleteDefinition(page, creds, `required_aisle_${suffix}`)
      if (passed) await cleanup
      else await cleanup.catch(() => undefined)
    }
  })

  test('a definition for customers is offered on a customer and keeps its value', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const label = `E2E Tier ${suffix}`
    await createDefinition(page, { label, key: `tier_${suffix}`, appliesTo: /^customers$/i })

    const email = `e2e-cf-customer-${suffix}@example.com`
    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /new customer/i }).click()
    await page.locator('#email').fill(email)
    await page.getByRole('button', { name: /^create customer$/i }).click()
    await expect(page.getByRole('heading', { name: email })).toBeVisible({ timeout: 15_000 })

    const customFields = page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
    await customFields.getByRole('button', { name: /^edit$/i }).click()
    await customFields.getByLabel(new RegExp(`^${label}$`, 'i')).fill('Gold')
    await customFields.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/custom fields saved/i)).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expandCustomFieldsCard(page)
    await expect(customFields.getByText('Gold')).toBeVisible({ timeout: 15_000 })
  })

  test('a field customers fill in is marked on the customer, and a staff field is not', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const staffLabel = `E2E Staff Note ${suffix}`
    await createDefinition(page, {
      label: staffLabel,
      key: `staff_note_${suffix}`,
      appliesTo: /^customers$/i,
    })
    await expect(rowButton(page, staffLabel)).toBeVisible({ timeout: 15_000 })

    const customerLabel = `E2E Birthday ${suffix}`
    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^customers$/i }).click()
    await page.getByRole('switch', { name: /visible on storefront/i }).click()
    await page.getByRole('switch', { name: /customers fill this in/i }).click()
    await page.getByLabel(/^label$/i).fill(customerLabel)
    await fillCustomFieldKey(page, `birthday_${suffix}`)
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, customerLabel)).toBeVisible({ timeout: 15_000 })

    const email = `e2e-cf-from-customer-${suffix}@example.com`
    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /new customer/i }).click()
    await page.locator('#email').fill(email)
    await page.getByRole('button', { name: /^create customer$/i }).click()
    await expect(page.getByRole('heading', { name: email })).toBeVisible({ timeout: 15_000 })

    await expandCustomFieldsCard(page)
    const customFields = page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
    const row = (label: string) => customFields.locator('dt').filter({ hasText: label })
    await expect(row(customerLabel).getByText(/^from customer$/i)).toBeVisible({ timeout: 15_000 })
    await row(customerLabel)
      .getByRole('button', { name: /^from customer$/i })
      .hover()
    await expect(page.getByText(/the customer fills this in on the storefront/i)).toBeVisible()
    await expect(row(staffLabel)).toBeVisible()
    await expect(row(staffLabel).getByText(/^from customer$/i)).toHaveCount(0)

    // The mark stays beside the field while staff edit it, without renaming the input.
    await customFields.getByRole('button', { name: /^edit$/i }).click()
    await expect(customFields.getByLabel(new RegExp(`^${customerLabel}$`, 'i'))).toBeVisible()
    await expect(customFields.getByText(/^from customer$/i)).toHaveCount(1)
  })

  test('a choice field and a length rule are offered on a customer and checked before saving', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const tier = `E2E Tier Choice ${suffix}`
    const code = `E2E Code ${suffix}`

    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^customers$/i }).click()
    await page.getByLabel(/^label$/i).fill(tier)
    await fillCustomFieldKey(page, `tier_choice_${suffix}`)
    await page.locator('#cfd-field-type').click()
    await page.getByRole('option', { name: /^choice$/i }).click()
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(page.getByText(/add at least one choice/i)).toBeVisible()

    await page.getByRole('button', { name: /^add choice$/i }).click()
    await page.getByLabel(/^value$/i).fill('gold')
    await page.getByLabel(/^display label$/i).fill('Gold tier')
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, tier)).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^customers$/i }).click()
    await page.getByLabel(/^label$/i).fill(code)
    await fillCustomFieldKey(page, `code_${suffix}`)
    await page.getByLabel(/^maximum characters$/i).fill('3')
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, code)).toBeVisible({ timeout: 15_000 })

    const email = `e2e-cf-rules-${suffix}@example.com`
    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /new customer/i }).click()
    await page.locator('#email').fill(email)
    await page.getByRole('button', { name: /^create customer$/i }).click()
    await expect(page.getByRole('heading', { name: email })).toBeVisible({ timeout: 15_000 })

    const customFields = page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
    await customFields.getByRole('button', { name: /^edit$/i }).click()
    await customFields.getByLabel(new RegExp(`^${tier}$`, 'i')).click()
    await page.getByRole('option', { name: /^gold tier$/i }).click()

    const codeInput = customFields.getByLabel(new RegExp(`^${code}$`, 'i'))
    await codeInput.fill('ABCD')
    await expect(customFields.getByText(/use at most 3 characters/i)).toBeVisible()
    await customFields.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/fix these custom fields before saving/i)).toBeVisible()

    await codeInput.fill('ABC')
    await customFields.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/custom fields saved/i)).toBeVisible({ timeout: 15_000 })

    await page.reload()
    await expandCustomFieldsCard(page)
    await expect(customFields.getByText('Gold tier')).toBeVisible({ timeout: 15_000 })
    await expect(customFields.getByText('ABC', { exact: true })).toBeVisible()
  })

  test('a pattern rule refuses an unusable pattern and checks text on a customer before saving', async ({
    page,
  }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    const suffix = Date.now()
    const code = `E2E Pattern ${suffix}`

    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()
    await page.getByRole('option', { name: /^customers$/i }).click()
    await page.getByLabel(/^label$/i).fill(code)
    await fillCustomFieldKey(page, `pattern_${suffix}`)
    const pattern = page.getByLabel(/^pattern$/i)
    await pattern.fill('(a)\\1')
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(page.getByText(/regex must be a valid pattern/i).first()).toBeVisible({
      timeout: 15_000,
    })

    await pattern.fill('[A-Z]{3}-\\d{4}')
    await page.getByRole('button', { name: /create custom field/i }).click()
    await expect(rowButton(page, code)).toBeVisible({ timeout: 15_000 })

    const email = `e2e-cf-pattern-${suffix}@example.com`
    await page.goto(`/${creds.store_id}/customers`)
    await page.getByRole('button', { name: /new customer/i }).click()
    await page.locator('#email').fill(email)
    await page.getByRole('button', { name: /^create customer$/i }).click()
    await expect(page.getByRole('heading', { name: email })).toBeVisible({ timeout: 15_000 })

    const customFields = page
      .locator('[data-slot="card"]')
      .filter({ has: page.locator('[data-slot="card-title"]', { hasText: /^custom fields$/i }) })
    await customFields.getByRole('button', { name: /^edit$/i }).click()
    const codeInput = customFields.getByLabel(new RegExp(`^${code}$`, 'i'))
    await codeInput.fill('abc-1234')
    await expect(customFields.getByText(/does not match the required format/i)).toBeVisible()
    await customFields.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/fix these custom fields before saving/i)).toBeVisible()

    await codeInput.fill('ABC-1234')
    await customFields.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(/custom fields saved/i)).toBeVisible({ timeout: 15_000 })
  })

  // Every record type Spree offers has a screen that edits its fields, so the
  // picker lists them together. "Through the API only" is kept for types an
  // application registers itself.
  test('offers only record types a screen can edit', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, PATH(creds.store_id), CTA)

    await page.getByRole('button', { name: CTA }).click()
    await page.locator('#cfd-resource-type').click()

    const listbox = page.getByRole('listbox')
    await expect(listbox.getByRole('option', { name: /^stock transfers$/i })).toBeVisible()
    await expect(listbox.getByRole('option', { name: /^line items$/i })).toBeVisible()
    await expect(listbox.getByRole('option', { name: /^returns$/i })).toBeVisible()
    await expect(listbox.getByRole('option', { name: /^suppliers$/i })).toBeVisible()
    await expect(listbox.getByText(/^through the api only$/i)).toHaveCount(0)
    await expect(listbox.getByRole('option', { name: /^payments$/i })).toHaveCount(0)
    await expect(listbox.getByRole('option', { name: /^addresses$/i })).toHaveCount(0)
  })
})
