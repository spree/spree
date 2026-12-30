import { expect, test } from '@playwright/test'
import { adminRequest, createPlacedOrder, login } from './helpers'

test.describe('order fees and discounts on the timeline', () => {
  test('shows a fee added to and removed from a placed order', async ({ page }) => {
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const label = `Gift wrap ${Date.now()}`
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    await page.getByRole('button', { name: /^add fee$/i }).click({ timeout: 15_000 })
    const dialog = page.getByRole('dialog')
    await dialog.getByLabel(/label/i).fill(label)
    await dialog.getByLabel(/amount/i).fill('3.50')
    await dialog.getByRole('button', { name: /^add fee$/i }).click()
    await expect(dialog).toBeHidden({ timeout: 15_000 })

    const changes = page.locator('[data-kind="order_change.confirmed"]')
    await expect(changes).toHaveCount(1, { timeout: 15_000 })
    await changes.first().getByRole('button', { name: 'Show details' }).click()
    await expect(changes.getByText(`Added the fee “${label}” ($3.50)`)).toBeVisible()

    await page
      .getByTestId('record-item')
      .filter({ hasText: label })
      .getByRole('button', { name: /actions/i })
      .click()
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    // Newest first. The fee's row is gone, so the change names it.
    await expect(changes).toHaveCount(2, { timeout: 15_000 })
    await changes.first().getByRole('button', { name: 'Show details' }).click()
    await expect(changes.getByText(`Removed the fee “${label}” ($3.50)`)).toBeVisible()
  })

  test('shows what a removed discount took off', async ({ page }) => {
    const label = `Goodwill ${Date.now()}`
    const creds = await login(page)
    const order = await createPlacedOrder(page, creds.accessToken, { quantity: 1, ship: false })
    const { data } = await adminRequest<{ data: { id: string }[] }>(
      page,
      creds,
      'post',
      `/orders/${order.id}/discounts`,
      { label, value: '1.00' },
    )
    await adminRequest(page, creds, 'delete', `/orders/${order.id}/discounts/${data[0].id}`)
    await page.goto(`/${creds.store_id}/orders/${order.id}`)

    const removal = page.locator('[data-kind="order_change.confirmed"]').first()
    await removal.getByRole('button', { name: 'Show details' }).click({ timeout: 15_000 })
    await expect(removal.getByText(`Removed the discount “${label}” (-$1.00)`)).toBeVisible()
  })
})
