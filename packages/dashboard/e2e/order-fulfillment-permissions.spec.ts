import { expect, test } from '@playwright/test'
import { addTeammate, adminRequest, createPlacedOrder, login, TEAMMATE_PASSWORD } from './helpers'

// An order's fulfillments are their own permission, so a teammate who reads
// orders but not fulfillments gets the order without them — and must not be
// shown its items as still waiting to ship.
test.describe('order fulfillment permissions', () => {
  test('shows staff without the fulfillments permission the items, not the fulfillments', async ({
    page,
  }) => {
    const session = await login(page)
    const order = await createPlacedOrder(page, session.accessToken, { ship: false })
    const stamp = Date.now()
    const email = `e2e-orders-reader-${stamp}@example.com`

    const role = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-orders-reader-${stamp}`,
      permissions: ['read_orders', 'read_customers', 'read_products'],
    })
    await addTeammate(page, session, email, role.id)

    const fulfillments = page.getByRole('heading', { level: 2, name: /^fulfillments/i })

    // The admin sees the order's fulfillments.
    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(fulfillments).toBeVisible({ timeout: 15_000 })

    // The teammate sees the order, but not its fulfillments.
    await login(page, { email, password: TEAMMATE_PASSWORD })
    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(page.getByRole('heading', { level: 1, name: order.number })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByRole('heading', { level: 2, name: /^payments/i })).toBeVisible()
    await expect(fulfillments).toHaveCount(0)
    await expect(page.getByRole('heading', { level: 2, name: /^items/i })).toBeVisible()
    await expect(page.getByText(/still to fulfill/i)).toHaveCount(0)

    // Without the fulfillments the editor cannot tell which units shipped.
    await expect(page.getByRole('link', { name: 'Edit order' })).toHaveCount(0)
    await page.goto(`/${session.store_id}/orders/${order.id}/edit`)
    await expect(page.getByText(/permission to view fulfillments/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByRole('heading', { level: 2, name: /^items/i })).toHaveCount(0)
  })

  // Applying a gift card spends it, so the API asks for the gift cards
  // permission as well as the orders one.
  test('offers a gift card only to staff who may change gift cards', async ({ page }) => {
    const session = await login(page)
    const stamp = Date.now()
    const order = await adminRequest<{ id: string }>(page, session, 'post', '/orders', {
      email: `e2e-gift-card-draft-${stamp}@example.com`,
    })
    const email = `e2e-order-editor-${stamp}@example.com`
    const role = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-order-editor-${stamp}`,
      permissions: ['write_orders', 'read_customers', 'read_products'],
    })
    await addTeammate(page, session, email, role.id)

    const discountsCard = page.locator('[data-slot="card"]').filter({
      has: page.locator('[data-slot="card-title"]', { hasText: /^discounts & credit$/i }),
    })
    // One for the discount code, one for the gift card.
    const apply = discountsCard.getByRole('button', { name: /^apply$/i })

    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(discountsCard.getByText(/^gift card$/i)).toBeVisible({ timeout: 15_000 })
    await expect(apply).toHaveCount(2)

    await login(page, { email, password: TEAMMATE_PASSWORD })
    await page.goto(`/${session.store_id}/orders/${order.id}`)
    await expect(discountsCard.getByText(/^gift card$/i)).toBeVisible({ timeout: 15_000 })
    await expect(apply).toHaveCount(1)
  })
})
