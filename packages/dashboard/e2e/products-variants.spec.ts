import { expect, test } from '@playwright/test'
import { createCustomFieldDefinition, deleteCustomFieldDefinition, login } from './helpers'
import {
  addOptionToVariants,
  createProduct,
  seedOptionType,
  variantsCard as variantsCardLocator,
} from './products-helpers'

test.describe('product variants', () => {
  test('builds variants from two option types and persists them', async ({ page }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red', 'blue', 'green'])
    const sizeLabel = await seedOptionType(page, creds.store_id, 'size', ['s', 'm', 'l'])

    const productName = `E2E Variants ${Date.now()}`
    await createProduct(page, creds.store_id, productName)

    await addOptionToVariants(page, colorLabel, ['Red', 'Blue', 'Green'])
    await addOptionToVariants(page, sizeLabel, ['S', 'M', 'L'])

    // 3 × 3 = 9 generated rows. Each row shows composeOptionsText
    // ("Color: Red, Size: S"); asserting on SKU input count is
    // order-independent — 3 × 3 = 9 variants means 9 SKU inputs.
    const variantsCard = variantsCardLocator(page)
    const skuInputs = variantsCard.getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(9, { timeout: 15_000 })

    // Fill SKUs on the first three rows so we can confirm round-trip persistence.
    await skuInputs.nth(0).fill('TSHIRT-RED-S')
    await skuInputs.nth(1).fill('TSHIRT-RED-M')
    await skuInputs.nth(2).fill('TSHIRT-RED-L')

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
      timeout: 30_000,
    })

    // Reload — all 9 SKU rows must still be there.
    await page.reload()
    await expect(skuInputs).toHaveCount(9, { timeout: 15_000 })
    await expect(skuInputs.nth(0)).toHaveValue('TSHIRT-RED-S')
    await expect(skuInputs.nth(1)).toHaveValue('TSHIRT-RED-M')
    await expect(skuInputs.nth(2)).toHaveValue('TSHIRT-RED-L')
  })

  // The storefront builds its option pickers from the product's option types,
  // so options added on the Variants card must link their types to the product.
  test('links the option types picked on the Variants card to the product', async ({ page }) => {
    const session = await login(page)

    const sizeLabel = await seedOptionType(page, session.store_id, 'size', ['s'])
    const colorLabel = await seedOptionType(page, session.store_id, 'color', ['black'])

    await createProduct(page, session.store_id, `E2E Option Types ${Date.now()}`)
    const productId = new URL(page.url()).pathname.split('/').pop()

    await addOptionToVariants(page, sizeLabel, ['S'])
    await addOptionToVariants(page, colorLabel, ['Black'])
    await expect(variantsCardLocator(page).getByRole('textbox', { name: /^sku$/i })).toHaveCount(
      1,
      { timeout: 15_000 },
    )

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
      timeout: 30_000,
    })

    const res = await page.request.get(`/api/v3/admin/products/${productId}`, {
      headers: { Authorization: `Bearer ${session.accessToken}` },
      params: { expand: 'option_types' },
    })
    expect(res.status(), await res.text()).toBe(200)
    const product = (await res.json()) as { option_types: { label: string }[] }
    expect(product.option_types.map((optionType) => optionType.label)).toEqual([
      sizeLabel,
      colorLabel,
    ])
  })

  test('removes a variant row and persists the deletion', async ({ page }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red', 'blue'])

    const productName = `E2E Variant Delete ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red', 'Blue'])

    const variantsCard = variantsCardLocator(page)

    // Matrix renders the option value name both as a badge AND in a table
    // cell, so `.getByText('Red')` is ambiguous (strict mode violation).
    // Scope to the first match to assert presence — the symmetric "not
    // visible" check tolerates `count = 0`, so leave that as-is below.
    await expect(variantsCard.getByText('Red').first()).toBeVisible({ timeout: 15_000 })
    await expect(variantsCard.getByText('Blue').first()).toBeVisible()

    // Remove the Blue row via its row-level remove button. Aria-label is
    // `Remove ${variant.label}` and label = composeOptionsText → "<Type>: Blue".
    await variantsCard.getByRole('button', { name: /^remove .*\bblue$/i }).click()
    await expect(variantsCard.getByText('Blue')).toHaveCount(0)

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
      timeout: 30_000,
    })

    await page.reload()
    await expect(variantsCard.getByText('Red').first()).toBeVisible({ timeout: 15_000 })
    await expect(variantsCard.getByText('Blue')).toHaveCount(0)
  })

  test('removes the variants that no longer match the options when the product is saved', async ({
    page,
  }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red', 'blue'])
    const sizeLabel = await seedOptionType(page, creds.store_id, 'size', ['s', 'm'])

    const productName = `E2E Variant Orphans ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red', 'Blue'])

    const variantsCard = variantsCardLocator(page)
    const skuInputs = variantsCard.getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })
    const suffix = Date.now()
    await skuInputs.nth(0).fill(`OLD-RED-${suffix}`)
    await skuInputs.nth(1).fill(`OLD-BLUE-${suffix}`)

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 30_000 })
    await page.reload()
    await expect(skuInputs).toHaveCount(2, { timeout: 15_000 })

    const banner = variantsCard.getByText(
      /2 existing variants no longer match the selected options/i,
    )
    await addOptionToVariants(page, sizeLabel, ['S', 'M'])
    await expect(banner).toBeVisible()
    await expect(skuInputs).toHaveCount(4)

    // Cancelling one row's edit sheet leaves the pending removal alone.
    await variantsCard
      .getByRole('button', { name: /^edit /i })
      .first()
      .click()
    const sheet = page.getByRole('dialog')
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet).toBeHidden()
    await expect(banner).toBeVisible()

    // Discard puts the old variants back and settles the banner.
    await page.getByRole('button', { name: /^discard$/i }).click()
    await expect(banner).toBeHidden()
    await expect(skuInputs).toHaveCount(2)
    await expect(skuInputs.nth(0)).toHaveValue(`OLD-RED-${suffix}`)

    // Neither Keep all nor Remove is pressed: the banner's word stands.
    await addOptionToVariants(page, sizeLabel, ['S', 'M'])
    await expect(banner).toBeVisible()
    await expect(skuInputs).toHaveCount(4)

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 30_000 })
    await expect(variantsCard.getByText(/no longer match the selected options/i)).toHaveCount(0)

    await page.reload()
    await expect(skuInputs).toHaveCount(4, { timeout: 15_000 })
    for (const input of await skuInputs.all()) {
      await expect(input).not.toHaveValue(new RegExp(`^OLD-.*-${suffix}$`))
    }
  })

  test('makes the Variants card read-only while a save is in flight', async ({ page }) => {
    const creds = await login(page)
    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red', 'blue'])

    const productName = `E2E Variant In Flight ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red'])
    const variantsCard = variantsCardLocator(page)
    const skuInputs = variantsCard.getByRole('textbox', { name: /^sku$/i })
    await expect(skuInputs).toHaveCount(1, { timeout: 15_000 })
    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 30_000 })
    await page.reload()
    await expect(skuInputs).toHaveCount(1, { timeout: 15_000 })

    // Hold each product save until released, so the card can be checked while
    // it is in flight.
    let releaseSave: () => void = () => {}
    const holdNextSave = () =>
      new Promise<void>((resolve) => {
        releaseSave = resolve
      })
    let saveHeld = holdNextSave()
    await page.route(/\/api\/v3\/admin\/products\/prod_[^/?]+(\?.*)?$/, async (route) => {
      if (route.request().method() === 'PATCH') await saveHeld
      await route.continue()
    })

    await page.getByLabel(/^name$/i).fill(`${productName} (renamed)`)
    // Save from inside an open variant sheet, which sits outside the card.
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    const sheet = page.getByRole('dialog')
    const sheetSku = sheet.getByLabel(/^sku$/i)
    await expect(sheetSku).toBeEnabled()
    await page.keyboard.press('ControlOrMeta+s')

    await expect(sheetSku).toBeDisabled()
    // The open sheet hides the card from the accessibility tree, so check the
    // fieldset that holds every one of the card's controls.
    const cardControls = variantsCard.locator('fieldset').first()
    await expect(cardControls).toHaveAttribute('disabled')

    releaseSave()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 30_000 })
    await expect(sheetSku).toBeEnabled()
    await sheet.getByRole('button', { name: /^done$/i }).click()
    await expect(sheet).toBeHidden()
    await expect(cardControls).not.toHaveAttribute('disabled')
    await expect(variantsCard.getByRole('button', { name: /add option/i })).toBeEnabled()

    // The image picker sits outside the card too: a save started from it closes it.
    saveHeld = holdNextSave()
    await page.getByLabel(/^name$/i).fill(`${productName} (again)`)
    await variantsCard.getByRole('button', { name: /^images for .*\bred$/i }).click()
    const picker = page.getByRole('dialog', { name: /^images for .*\bred$/i })
    await expect(picker).toBeVisible()
    await page.keyboard.press('ControlOrMeta+s')
    await expect(picker).toBeHidden()
    await expect(cardControls).toHaveAttribute('disabled')
    releaseSave()
    await expect(page.getByText(/product saved/i).last()).toBeVisible({ timeout: 30_000 })
  })

  test('opens the per-variant edit sheet and edits SKU, weight and dimension unit', async ({
    page,
  }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red'])

    const productName = `E2E Variant Sheet ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red'])

    const variantsCard = variantsCardLocator(page)

    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByRole('heading', { name: /edit variant — .*\bred$/i })).toBeVisible()

    // Scope to the sheet so we don't fight with the matrix row's SKU input,
    // which is registered on the same form path (matrix uses register; the
    // sheet uses Controller — both stay in sync, but the test wants to
    // verify the sheet's UI specifically).
    await sheet.getByLabel(/^sku$/i).fill('SKU-SHEET-1')
    await sheet.getByLabel(/^weight$/i).fill('1.5')
    // Feet: the last unit the server accepts, once missing from this picker.
    await sheet.locator('[id$="-dim-unit"]').click()
    await page.getByRole('option', { name: 'ft', exact: true }).click()
    await expect(sheet.locator('[id$="-dim-unit"]')).toHaveText('ft')

    await sheet.getByRole('button', { name: /^done$/i }).click()
    await expect(sheet).toBeHidden()

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
      timeout: 30_000,
    })

    await page.reload()
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    const reopened = page.getByRole('dialog')
    await expect(reopened.getByLabel(/^sku$/i)).toHaveValue('SKU-SHEET-1')
    await expect(reopened.getByLabel(/^weight$/i)).toHaveValue('1.5')
    await expect(reopened.locator('[id$="-dim-unit"]')).toHaveText('ft')
  })

  test('refuses an HS code with letters and keeps the saved one', async ({ page }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red'])

    const productName = `E2E Variant HS Code ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red'])

    const variantsCard = variantsCardLocator(page)
    const saveButton = page.getByRole('button', { name: /save product/i })

    const setHsCode = async (value: string) => {
      await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
      const sheet = page.getByRole('dialog')
      await sheet.getByLabel(/^hs code$/i).fill(value)
      await sheet.getByRole('button', { name: /^done$/i }).click()
      await expect(sheet).toBeHidden()
      await saveButton.click()
    }

    await setHsCode('85101000')
    await expect(saveButton).toBeDisabled({ timeout: 30_000 })

    await setHsCode('ABCDEF')
    await expect(page.getByRole('alert').filter({ hasText: /hs code/i })).toBeVisible({
      timeout: 30_000,
    })

    await page.reload()
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    await expect(page.getByRole('dialog').getByLabel(/^hs code$/i)).toHaveValue('85101000')
  })

  test('records what a variant costs, for the margin reports', async ({ page }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red'])

    const productName = `E2E Variant Cost ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red'])

    const variantsCard = variantsCardLocator(page)
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    const sheet = page.getByRole('dialog')
    await sheet.getByLabel(/^cost per item$/i).fill('12.35')
    await sheet.getByRole('button', { name: /^done$/i }).click()
    await expect(sheet).toBeHidden()

    const saveButton = page.getByRole('button', { name: /save product/i })
    await saveButton.click()
    await expect(saveButton).toBeDisabled({ timeout: 30_000 })

    await page.reload()
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    const reopened = page.getByRole('dialog')
    await expect(reopened.getByLabel(/^cost per item$/i)).toHaveValue(/^12\.35/)

    // Clearing the field removes the cost rather than keeping the old one.
    await reopened.getByLabel(/^cost per item$/i).fill('')
    await reopened.getByRole('button', { name: /^done$/i }).click()
    await expect(reopened).toBeHidden()
    await saveButton.click()
    await expect(saveButton).toBeDisabled({ timeout: 30_000 })

    await page.reload()
    await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
    await expect(page.getByRole('dialog').getByLabel(/^cost per item$/i)).toHaveValue('')
  })

  test('reads weights typed into the bulk editor with grouping and a decimal comma', async ({
    page,
  }) => {
    const creds = await login(page)

    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red', 'blue'])

    const productName = `E2E Bulk Weights ${Date.now()}`
    await createProduct(page, creds.store_id, productName)
    await addOptionToVariants(page, colorLabel, ['Red', 'Blue'])

    const variantsCard = variantsCardLocator(page)
    await variantsCard.getByRole('button', { name: /^bulk edit$/i }).click()
    const grid = page.getByRole('dialog')

    // A spreadsheet cell is read-only until double-clicked.
    for (const [variant, typed] of [
      ['Red', '1,500'],
      ['Blue', '2,5'],
    ]) {
      const cell = grid.getByLabel(new RegExp(`^weight — .*\\b${variant}$`, 'i'))
      await cell.dblclick()
      await cell.fill(typed)
      await cell.press('Enter')
    }
    await expect(grid.getByLabel(/^weight — .*\bred$/i)).toHaveValue('1500')
    await expect(grid.getByLabel(/^weight — .*\bblue$/i)).toHaveValue('2.5')

    // A value that is not a number in either format leaves the cell as it was.
    const red = grid.getByLabel(/^weight — .*\bred$/i)
    await red.dblclick()
    await red.fill('1.234,5')
    await red.press('Enter')
    await expect(red).toHaveValue('1500')

    await grid.getByRole('button', { name: /^done$/i }).click()
    await expect(grid).toBeHidden()

    await page.getByRole('button', { name: /save product/i }).click()
    await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
      timeout: 30_000,
    })

    await page.reload()
    for (const [variant, weight] of [
      ['red', '1500'],
      ['blue', '2.5'],
    ]) {
      await variantsCard
        .getByRole('button', { name: new RegExp(`^edit .*\\b${variant}$`, 'i') })
        .click()
      const sheet = page.getByRole('dialog')
      await expect(sheet.getByLabel(/^weight$/i)).toHaveValue(weight)
      await sheet.getByRole('button', { name: /^done$/i }).click()
      await expect(sheet).toBeHidden()
    }
  })

  test('saves a custom field from the variant sheet', async ({ page }) => {
    const creds = await login(page)
    const definition = await createCustomFieldDefinition(page, creds.accessToken, 'variant')
    const colorLabel = await seedOptionType(page, creds.store_id, 'color', ['red'])

    try {
      await createProduct(page, creds.store_id, `E2E Variant Custom Field ${Date.now()}`)
      await addOptionToVariants(page, colorLabel, ['Red'])
      // Only a saved variant has an id to hang the value on.
      await page.getByRole('button', { name: /save product/i }).click()
      await expect(page.getByRole('button', { name: /save product/i })).toBeDisabled({
        timeout: 30_000,
      })

      // Edited like the rest of the sheet: Done keeps it, Cancel drops it.
      const variantsCard = variantsCardLocator(page)
      await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
      const sheet = page.getByRole('dialog')
      await sheet.getByLabel(definition.label).fill('Matte')
      await sheet.getByRole('button', { name: /^done$/i }).click()
      await expect(sheet).toBeHidden({ timeout: 15_000 })

      await page.reload()
      await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
      const reopened = page.getByRole('dialog')
      await expect(reopened.getByLabel(definition.label)).toHaveValue('Matte', { timeout: 15_000 })

      await reopened.getByLabel(definition.label).fill('Gloss')
      await reopened.getByRole('button', { name: /^cancel$/i }).click()
      await page.reload()
      await variantsCard.getByRole('button', { name: /^edit .*\bred$/i }).click()
      await expect(page.getByRole('dialog').getByLabel(definition.label)).toHaveValue('Matte', {
        timeout: 15_000,
      })
    } finally {
      await deleteCustomFieldDefinition(page, creds.accessToken, definition.id)
    }
  })
})
