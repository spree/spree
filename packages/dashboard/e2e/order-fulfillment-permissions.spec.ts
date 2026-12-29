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
})
