import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { addTextFilter, login } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const stamp = Date.now()

let fixture: {
  agent_order_id: string
  agent_order_number: string
  plain_order_id: string
  plain_order_number: string
}

// The agent columns are written only by the server when a cart is created, so
// the order an agent started is seeded with them directly.
test.beforeAll(() => {
  test.setTimeout(120_000)
  fixture = JSON.parse(
    runRailsBootstrap(
      `
      Spree::Events.disable!
      store = Spree::Store.default
      agent_order = Spree::Order.create!(store: store, email: 'buyer@example.com', currency: 'USD', status: 'placed', completed_at: Time.current)
      Spree::Order.where(id: agent_order.id).update_all(
        agent_user_agent: 'ExampleAgent-${stamp}/1.0', agent_profile_url: 'https://agent-${stamp}.example.com/profile',
        agent_verified: true, agent_handed_off_at: Time.current
      )
      plain_order = Spree::Order.create!(store: store, email: 'buyer@example.com', currency: 'USD', status: 'placed', completed_at: Time.current)
      puts({ agent_order_id: agent_order.prefixed_id, agent_order_number: agent_order.number,
             plain_order_id: plain_order.prefixed_id, plain_order_number: plain_order.number }.to_json)
    `,
      railsEnv,
    ),
  )
})

test.describe('the shopping agent behind an order', () => {
  test('shows the agent, that it was verified and that the buyer took it over', async ({
    page,
  }) => {
    const { store_id } = await login(page)
    await page.goto(`/${store_id}/orders/${fixture.agent_order_id}`)

    const card = page.locator('[data-slot="card"]').filter({ hasText: /shopping agent/i })
    await expect(card).toBeVisible({ timeout: 15_000 })
    await expect(card.getByText(`agent-${stamp}.example.com`, { exact: true })).toBeVisible()
    await expect(card.getByText(`https://agent-${stamp}.example.com/profile`)).toBeVisible()
    await expect(card.getByText(/^verified$/i)).toBeVisible()
    await expect(card.getByText(/the buyer took this cart over/i)).toBeVisible()
  })

  test('filters the orders list by the agent', async ({ page }) => {
    const { store_id } = await login(page)
    await page.goto(`/${store_id}/orders`)

    await addTextFilter(page, /^shopping agent$/i, /^contains$/i, `ExampleAgent-${stamp}`)
    await expect(page.getByRole('row').filter({ hasText: fixture.agent_order_number })).toBeVisible(
      { timeout: 15_000 },
    )
    await expect(page.getByText(fixture.plain_order_number)).toHaveCount(0)
  })

  test('shows no agent on an order no agent started', async ({ page }) => {
    const { store_id } = await login(page)
    await page.goto(`/${store_id}/orders/${fixture.plain_order_id}`)

    await expect(page.getByText(fixture.plain_order_number).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/shopping agent/i)).toHaveCount(0)
  })
})
