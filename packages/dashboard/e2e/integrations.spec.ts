import { expect, type Page, test } from '@playwright/test'
import { login } from './helpers'

const INTEGRATIONS_PATH = (storeId: string) => `/${storeId}/settings/integrations`

// Seeds its own payment method rather than toggling a shared one. Only
// third-party methods other than test gateways are listed here, so it seeds
// `E2E Gateway`, which global-setup registers in place of a provider gem.
// Every test deletes the one it seeded — a deleted method no longer counts
// as installed.
async function seedPaymentMethod(page: Page, storeId: string, accessToken: string, name: string) {
  const res = await page.request.post('/api/v3/admin/payment_methods', {
    headers: { 'X-Spree-Store-Id': storeId, Authorization: `Bearer ${accessToken}` },
    data: { type: 'e2e_gateway', name, active: true },
  })
  if (!res.ok()) {
    throw new Error(`Failed to seed payment method "${name}": ${res.status()} ${await res.text()}`)
  }
  return ((await res.json()) as { id: string }).id
}

async function deletePaymentMethod(page: Page, storeId: string, accessToken: string, id: string) {
  await page.request.delete(`/api/v3/admin/payment_methods/${id}`, {
    headers: { 'X-Spree-Store-Id': storeId, Authorization: `Bearer ${accessToken}` },
  })
}

function paymentMethodCard(page: Page, name: string) {
  const toggle = page.getByRole('switch', { name: `Turn ${name} on or off` })
  return { toggle, card: page.locator('[data-slot="card"]').filter({ has: toggle }) }
}

test.describe('integrations', () => {
  // Methods the store handles itself, like store credit, stay off the
  // gallery, and so does Bogus: it only simulates payments.
  test('lists third-party payment providers alongside integrations', async ({ page }) => {
    const creds = await login(page)
    await page.goto(INTEGRATIONS_PATH(creds.store_id))

    await expect(page.getByRole('heading', { name: /^integrations$/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByRole('heading', { name: /^payments$/i })).toBeVisible()
    await expect(page.getByRole('link', { name: /manage payments/i })).toBeVisible()
    await expect(page.getByRole('switch', { name: /^turn e2e gateway on or off$/i })).toBeVisible()
    await expect(page.getByRole('switch', { name: /store credit/i })).toHaveCount(0)
    await expect(page.getByRole('switch', { name: /bogus/i })).toHaveCount(0)
  })

  // `E2E Relay` is registered by global-setup for this test: one setting of
  // each kind, each of which must save and come back as itself, with the
  // secret only ever returned as a mask.
  test('connects an integration and keeps its settings', async ({ page }) => {
    const creds = await login(page)
    await page.goto(INTEGRATIONS_PATH(creds.store_id))

    const card = page.locator('[data-slot="card"]').filter({ hasText: 'E2E Relay' })
    const sheet = page.getByRole('dialog')
    const accountId = sheet.locator('#preference-account_id')
    const secret = sheet.locator('#preference-api_secret')
    const interval = sheet.locator('#preference-sync_interval')
    const sandbox = sheet.getByRole('switch', { name: /^sandbox mode$/i })

    await card.getByRole('button', { name: /^connect$/i }).click()
    await expect(sheet.getByRole('heading', { name: 'E2E Relay' })).toBeVisible({
      timeout: 15_000,
    })
    // A new connection starts from the declared defaults.
    await expect(interval).toHaveValue('15')
    await expect(sandbox).toBeChecked()

    await accountId.fill('acct-e2e')
    await secret.fill('relay-secret-4321')
    // The eye shows what was typed, and hides it again.
    await expect(secret).toHaveAttribute('type', 'password')
    await sheet.getByRole('button', { name: /^show$/i }).click()
    await expect(secret).toHaveAttribute('type', 'text')
    await sheet.getByRole('button', { name: /^hide$/i }).click()
    await expect(secret).toHaveAttribute('type', 'password')
    await interval.fill('30')
    await sandbox.click()
    await sheet.getByRole('button', { name: /^connect$/i }).click()
    await expect(sheet).toHaveCount(0, { timeout: 15_000 })

    async function reopen() {
      await card.getByRole('button', { name: /^configure$/i }).click()
      await expect(sheet.getByRole('heading', { name: 'E2E Relay' })).toBeVisible({
        timeout: 15_000,
      })
    }

    await reopen()
    await expect(accountId).toHaveValue('acct-e2e')
    await expect(secret).toHaveText(/^•+4321$/)
    await expect(interval).toHaveValue('30')
    await expect(sandbox).not.toBeChecked()

    // Saving with the secret untouched keeps it.
    await accountId.fill('acct-e2e-2')
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(sheet).toHaveCount(0, { timeout: 15_000 })

    await page.reload()
    await reopen()
    await expect(accountId).toHaveValue('acct-e2e-2')
    await expect(secret).toHaveText(/^•+4321$/)
    await expect(interval).toHaveValue('30')
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet).toHaveCount(0)

    // Once it is live, a changed account id is checked as switching on is, and
    // a refused one leaves the working details in place.
    await card.getByRole('switch', { name: /^turn e2e relay on or off$/i }).click()
    // The card shows the new state before it is saved, and the sheet reads the
    // saved one, so wait for the save's own toast and reload.
    await expect(page.getByText('Integration updated')).toBeVisible({ timeout: 15_000 })
    await page.reload()
    await expect(card.getByText(/^active$/i)).toBeVisible({ timeout: 15_000 })

    await reopen()
    await accountId.fill('refused-acct')
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(sheet.getByRole('alert')).toHaveText('E2E Relay refused this account', {
      timeout: 15_000,
    })
    await sheet.getByRole('button', { name: /^cancel$/i }).click()
    await expect(sheet).toHaveCount(0)

    await page.reload()
    await expect(card.getByText(/^active$/i)).toBeVisible({ timeout: 15_000 })
    await reopen()
    await expect(accountId).toHaveValue('acct-e2e-2')

    await accountId.fill('acct-e2e-3')
    await sheet.getByRole('button', { name: /^save$/i }).click()
    await expect(sheet).toHaveCount(0, { timeout: 15_000 })
    await reopen()
    await expect(accountId).toHaveValue('acct-e2e-3')

    await sheet.getByRole('button', { name: /^disconnect$/i }).click()
    await page
      .getByRole('alertdialog')
      .or(page.getByRole('dialog', { name: /disconnect integration/i }))
      .getByRole('button', { name: /^disconnect$/i })
      .click()
    await expect(card.getByRole('button', { name: /^connect$/i })).toBeVisible({ timeout: 15_000 })
  })

  // Setting up a provider from its card already says which provider, so the
  // add sheet skips the provider picker.
  test('opens the add sheet for the chosen provider without a provider picker', async ({
    page,
  }) => {
    const creds = await login(page)
    await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}?add_payment_method=e2e_gateway`)

    const sheet = page.getByRole('dialog')
    await expect(sheet.getByRole('heading', { name: /^set up e2e gateway$/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(sheet.locator('#type')).toHaveCount(0)
    await expect(sheet.locator('#name')).toHaveValue('E2E Gateway')
  })

  test('switches a payment method off and back on from its card', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Toggle PM ${Date.now()}`
    const id = await seedPaymentMethod(page, creds.store_id, creds.accessToken, name)

    try {
      await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}?tab=payments`)
      const { toggle, card } = paymentMethodCard(page, name)
      await expect(toggle).toBeChecked({ timeout: 15_000 })

      await toggle.click()
      await expect(toggle).not.toBeChecked()
      await expect(card.getByText(/^disabled$/i)).toBeVisible()

      // Survives a reload, so the change was saved rather than only shown.
      await page.reload()
      await expect(toggle).not.toBeChecked({ timeout: 15_000 })

      await toggle.click()
      await expect(toggle).toBeChecked()
      await page.reload()
      await expect(toggle).toBeChecked({ timeout: 15_000 })
      await expect(card.getByText(/^active$/i)).toBeVisible()
    } finally {
      await deletePaymentMethod(page, creds.store_id, creds.accessToken, id)
    }
  })

  // The switch is optimistic: it moves before the server answers, which a
  // UI-only assertion cannot tell apart from a completed save. Holding the
  // request open is what proves both halves — moved early, reverted on failure.
  test('moves the switch at once and reverts it when the save fails', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Failing Toggle PM ${Date.now()}`
    const id = await seedPaymentMethod(page, creds.store_id, creds.accessToken, name)

    try {
      await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}?tab=payments`)
      const { toggle, card } = paymentMethodCard(page, name)
      await expect(toggle).toBeChecked({ timeout: 15_000 })

      let releaseSave: () => void = () => {}
      const saveHeld = new Promise<void>((resolve) => {
        releaseSave = resolve
      })
      await page.route(`**/api/v3/admin/payment_methods/${id}`, async (route) => {
        if (route.request().method() !== 'PATCH') return route.fallback()
        await saveHeld
        await route.fulfill({
          status: 500,
          contentType: 'application/json',
          body: JSON.stringify({ error: { code: 'internal_error', message: 'Server error' } }),
        })
      })

      await toggle.click()
      await expect(toggle).not.toBeChecked()
      await expect(card.getByText(/^disabled$/i)).toBeVisible()

      releaseSave()
      await expect(toggle).toBeChecked({ timeout: 15_000 })
      await expect(card.getByText(/^active$/i)).toBeVisible()
    } finally {
      await page.unrouteAll({ behavior: 'ignoreErrors' })
      await deletePaymentMethod(page, creds.store_id, creds.accessToken, id)
    }
  })

  // A second click while the first save is still open must win, even though
  // the first save finishes later — otherwise the older value overwrites it.
  test('saves the last choice when the switch is clicked again during a save', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Racing Toggle PM ${Date.now()}`
    const id = await seedPaymentMethod(page, creds.store_id, creds.accessToken, name)

    try {
      await page.goto(`${INTEGRATIONS_PATH(creds.store_id)}?tab=payments`)
      const { toggle } = paymentMethodCard(page, name)
      await expect(toggle).toBeChecked({ timeout: 15_000 })

      let releaseFirstSave: () => void = () => {}
      const firstSaveHeld = new Promise<void>((resolve) => {
        releaseFirstSave = resolve
      })
      let releaseSecondSave: () => void = () => {}
      const secondSaveHeld = new Promise<void>((resolve) => {
        releaseSecondSave = resolve
      })
      let saves = 0
      await page.route(`**/api/v3/admin/payment_methods/${id}`, async (route) => {
        if (route.request().method() !== 'PATCH') return route.fallback()
        saves += 1
        await (saves === 1 ? firstSaveHeld : secondSaveHeld)
        await route.fallback()
      })

      await toggle.click()
      await expect(toggle).not.toBeChecked()
      await toggle.click()
      await expect(toggle).toBeChecked()

      // Once the first save lands the list is refetched holding its value
      // (off). The switch must keep showing the latest choice regardless.
      const listRefetched = page.waitForResponse(
        (res) => res.request().method() === 'GET' && /\/payment_methods\?/.test(res.url()),
      )
      releaseFirstSave()
      await expect.poll(() => saves, { timeout: 15_000 }).toBe(2)
      // Let the refetched list reach the card before checking it; while the
      // second save is held, a card that dropped the latest choice stays off.
      await (await listRefetched).finished()
      await page.evaluate(
        () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
      )
      await expect(toggle).toBeChecked()

      releaseSecondSave()

      // The second save is forwarded, not awaited, by the route; wait for the
      // server to hold the final choice before reloading to read it back.
      await expect
        .poll(
          async () => {
            const res = await page.request.get(`/api/v3/admin/payment_methods/${id}`, {
              headers: {
                'X-Spree-Store-Id': creds.store_id,
                Authorization: `Bearer ${creds.accessToken}`,
              },
            })
            return ((await res.json()) as { active: boolean }).active
          },
          { timeout: 15_000 },
        )
        .toBe(true)

      await page.unrouteAll({ behavior: 'wait' })
      await page.reload()
      await expect(toggle).toBeChecked({ timeout: 15_000 })
    } finally {
      await page.unrouteAll({ behavior: 'ignoreErrors' })
      await deletePaymentMethod(page, creds.store_id, creds.accessToken, id)
    }
  })
})
