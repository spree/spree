import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { gotoIndex, login } from './helpers'
import {
  AGENTS_PATH,
  CLIENTS_PATH,
  CONNECT_CTA,
  clearRegistrations,
  connectKnownClient,
  listClients,
  REGISTER_CTA,
  registerClient,
  seedConnection,
} from './oauth-helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

// Nothing is seeded, so a store that has never connected an agent carries no
// registrations at all — the first thing a merchant sees.
test.describe('before any agent has been connected', () => {
  test('both screens say so rather than showing an empty table', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)

    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)
    await expect(page.getByText(/no agents have been connected/i)).toBeVisible({ timeout: 15_000 })

    await gotoIndex(page, CLIENTS_PATH(creds.store_id), REGISTER_CTA)
    await expect(page.getByText(/no clients registered/i)).toBeVisible({ timeout: 15_000 })
  })

  // The whole point of dropping the seeds: connecting works from nothing.
  test('connecting registers the first client', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const sheet = await connectKnownClient(page)
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await sheet.getByRole('button', { name: /^done$/i }).click()

    await expect(page.getByText('Claude').first()).toBeVisible({ timeout: 15_000 })
  })
})

test.describe('connecting an agent', () => {
  test('registers the client and shows what to paste into it', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const sheet = await connectKnownClient(page)

    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await expect(sheet.getByText(/mcp address/i)).toBeVisible()
    await expect(sheet.getByText(/client id/i)).toBeVisible()

    // Claude Code connects by command rather than by pasting an address, so
    // the two surfaces are tabbed rather than listed together.
    await sheet.getByRole('tab', { name: /claude code/i }).click()
    await expect(sheet.getByText(/claude mcp add/i)).toBeVisible()
  })

  // Claude Code calls back on `localhost` and the store only accepts the
  // registered port, so the command has to carry the client id and pin it.
  test('gives Claude Code a command with its client id and callback port', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const sheet = await connectKnownClient(page)
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await sheet.getByRole('tab', { name: /claude code/i }).click()
    const [client] = await listClients(page, creds.store_id, creds.accessToken)
    await expect(
      sheet.getByText(`--client-id ${client.client_id} --callback-port 3118`),
    ).toBeVisible()
  })

  // A Claude registration made before Claude Code's callback was added would
  // refuse it at sign-in, so connecting Claude again brings it up to date.
  test('adds the Claude Code callback to an older Claude registration', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)
    await registerClient(page, creds.store_id, creds.accessToken, {
      name: 'Claude',
      redirect_uri: 'https://claude.ai/api/mcp/auth_callback\nhttp://127.0.0.1/callback',
    })

    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)
    const sheet = await connectKnownClient(page)
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await sheet.getByRole('button', { name: /^done$/i }).click()

    // The missing callback is added and the ones already registered stay.
    await gotoIndex(page, CLIENTS_PATH(creds.store_id), REGISTER_CTA)
    const row = page.getByRole('row', { name: /Claude/ })
    await expect(row.getByText(/localhost:3118\/callback/)).toBeVisible({ timeout: 15_000 })
    await expect(row.getByText(/claude\.ai\/api\/mcp\/auth_callback/)).toBeVisible()
    await expect(row.getByText(/127\.0\.0\.1\/callback/)).toBeVisible()
  })

  // Revoking keeps the registration so the same client can be connected
  // again — which is exactly why the card has to say who holds access now.
  test('says who is connected through a registration', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const sheet = await connectKnownClient(page)
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await sheet.getByRole('button', { name: /^done$/i }).click()

    // Registered, but nobody has signed in through it yet.
    await expect(page.getByText(/nobody is connected through this agent/i).first()).toBeVisible({
      timeout: 15_000,
    })
  })
})

test.describe('connecting a client we do not know', () => {
  // A merchant picking Claude never types a callback. Choosing "Something
  // else" is the developer's path, and it is the only one where the field
  // that must be right is filled in by hand.
  test('asks for a callback only once Something else is chosen', async ({ page }) => {
    const creds = await login(page)
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    await page.getByRole('button', { name: CONNECT_CTA }).click()
    const sheet = page.getByRole('dialog')

    await expect(sheet.getByText(/callback url/i)).toHaveCount(0)

    await sheet.getByText(/any other client that speaks mcp/i).click()
    await expect(sheet.getByText(/callback url/i)).toBeVisible()

    const name = `CI custom ${Date.now()}`
    await sheet.locator('#mcp-other-name').fill(name)
    await sheet.locator('#mcp-other-uri').fill('https://custom.example.com/oauth/callback')
    await sheet.getByRole('button', { name: /^continue$/i }).click()

    // Its own client id, and no CLI tab — we publish no command for a client
    // we know nothing about.
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })
    await expect(sheet.getByText(/client id/i)).toBeVisible()
    await expect(sheet.getByRole('tab')).toHaveCount(0)

    await sheet.getByRole('button', { name: /^done$/i }).click()
    await expect(page.getByText(name).first()).toBeVisible({ timeout: 15_000 })
  })
  // Reconnecting under the same name is how a developer adds a callback
  // their client now uses; the ones already registered stay.
  test('adds a new callback when the same client connects again', async ({ page }) => {
    const creds = await login(page)
    const name = `CI reconnect ${Date.now()}`
    await registerClient(page, creds.store_id, creds.accessToken, {
      name,
      redirect_uri: 'https://old.example.com/oauth/callback',
    })
    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    await page.getByRole('button', { name: CONNECT_CTA }).click()
    const sheet = page.getByRole('dialog')
    await sheet.getByText(/any other client that speaks mcp/i).click()
    await sheet.locator('#mcp-other-name').fill(name)
    await sheet.locator('#mcp-other-uri').fill('https://new.example.com/oauth/callback')
    await sheet.getByRole('button', { name: /^continue$/i }).click()
    await expect(sheet.getByText(/ready to connect/i)).toBeVisible({ timeout: 15_000 })

    const client = (await listClients(page, creds.store_id, creds.accessToken)).find(
      (candidate) => candidate.name === name,
    )
    expect(client?.redirect_uri.split(/\s+/)).toEqual([
      'https://old.example.com/oauth/callback',
      'https://new.example.com/oauth/callback',
    ])
  })
})

// A store registers an agent once and every staff member connects to that
// same registration, so the card lists the people rather than the agent —
// and revoking has to cut off one of them without touching the rest.
test.describe('a connection someone holds', () => {
  test('names the person, what they approved, and when', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)
    await seedConnection(page, creds.store_id, creds.accessToken, { name: 'CI Connected' })

    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const card = page.locator('[data-slot="card"]').filter({ hasText: 'CI Connected' })
    await expect(card.getByText(creds.admin_email)).toBeVisible({ timeout: 15_000 })
    await expect(card.getByText(/view products/i).first()).toBeVisible()
  })

  // The bug this screen was rebuilt for: one row stood for the whole team,
  // so the only revoke available cut everybody off.
  test('revokes that one person and keeps the registration', async ({ page }) => {
    const creds = await login(page)
    await clearRegistrations(page, creds.store_id, creds.accessToken)
    await seedConnection(page, creds.store_id, creds.accessToken, { name: 'CI Revocable' })

    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)

    const card = page.locator('[data-slot="card"]').filter({ hasText: 'CI Revocable' })
    await expect(card.getByText(creds.admin_email)).toBeVisible({ timeout: 15_000 })

    await card
      .getByRole('button', { name: /open menu|actions/i })
      .first()
      .click()
    await page.getByRole('menuitem', { name: /revoke/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /revoke/i })
      .click()

    // The person goes; the agent stays, ready to be connected again.
    await expect(card.getByText(/nobody is connected through this agent/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText('CI Revocable').first()).toBeVisible()
  })
})

// An assistant can use the address of its own metadata document as its client
// id, so nobody registers it. Written directly: reading a document needs a
// public https address.
test.describe('an assistant nobody registered', () => {
  test('is shown and revoked with the agents, and is not an OAuth client', async ({ page }) => {
    const creds = await login(page)
    const host = `agent-${Date.now()}.example`
    runRailsBootstrap(
      `
      store = Spree::Store.find_by_prefix_id!('${creds.store_id}')
      admin = Spree.admin_user_class.find_by!(email: '${creds.admin_email}')
      client = Spree::OauthApplication.create!(uid: 'https://${host}/client.json', name: '${host}: Agent', confidential: false, redirect_uri: 'https://${host}/callback', client_id_metadata_materialized_at: Time.current)
      client.access_tokens.create!(store: store, resource_owner: admin, scopes: 'read_products', expires_in: 7200)
      puts({ id: client.prefixed_id }.to_json)
    `,
      railsEnv,
    )

    await gotoIndex(page, CLIENTS_PATH(creds.store_id), REGISTER_CTA)
    await expect(page.getByText(/no clients registered|callback url/i).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(host)).toHaveCount(0)

    await gotoIndex(page, AGENTS_PATH(creds.store_id), CONNECT_CTA)
    const card = page.locator('[data-slot="card"]').filter({ hasText: host })
    await expect(card.getByText(creds.admin_email)).toBeVisible({ timeout: 15_000 })

    await card
      .getByRole('button', { name: /open menu|actions/i })
      .first()
      .click()
    await page.getByRole('menuitem', { name: /revoke/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /revoke/i })
      .click()

    await expect(card).toHaveCount(0, { timeout: 15_000 })
  })
})

// Such an assistant belongs to no store, so its request names none.
test.describe('connecting an assistant nobody registered', () => {
  test('keeps the request through sign-in and asks which store to connect', async ({ page }) => {
    const suffix = Date.now()
    const email = `two-stores-${suffix}@example.com`
    const password = 'secret-password-123'
    const seeded = JSON.parse(
      runRailsBootstrap(
        `
        user = Spree.admin_user_class.create!(email: '${email}', password: '${password}')
        first = Spree::Store.default
        second = Spree::Store.create!(first.slice(:mail_from_address, :default_currency, :default_locale).merge(name: 'CI Second ${suffix}', url: 'second-${suffix}.example.com', code: 'second-${suffix}'))
        [first, second].each { |store| store.add_user(user) }
        puts({ second: second.prefixed_id }.to_json)
      `,
        railsEnv,
      ),
    ) as { second: string }
    const query = new URLSearchParams({
      client_id: `https://agent-${suffix}.example/client.json`,
      redirect_uri: `https://agent-${suffix}.example/callback`,
      response_type: 'code',
      state: 'kept-state',
    })

    await page.goto(`/connect?${query}`)
    await page.getByLabel(/email/i).fill(email)
    await page.getByLabel(/password/i).fill(password)
    await page.getByRole('button', { name: /^sign in$/i }).click()

    await expect(page.getByRole('heading', { name: 'Choose a store' })).toBeVisible({
      timeout: 15_000,
    })
    await page.getByRole('link', { name: `CI Second ${suffix}` }).click()

    await expect(page).toHaveURL(new RegExp(`/${seeded.second}/oauth/authorize`))
    await expect(page).toHaveURL(/state=kept-state/)
    await expect(page.getByRole('heading', { name: 'Authorize application' })).toBeVisible()
  })

  test('goes straight to approval with a single store', async ({ page }) => {
    const email = `one-store-${Date.now()}@example.com`
    const password = 'secret-password-123'
    const { store } = JSON.parse(
      runRailsBootstrap(
        `
        store = Spree::Store.default
        store.add_user(Spree.admin_user_class.create!(email: '${email}', password: '${password}'))
        puts({ store: store.prefixed_id }.to_json)
      `,
        railsEnv,
      ),
    ) as { store: string }

    await login(page, { email, password })
    await page.goto('/connect?client_id=abc&redirect_uri=https%3A%2F%2Fexample.test%2Fcb')

    await expect(page).toHaveURL(new RegExp(`/${store}/oauth/authorize`), { timeout: 15_000 })
  })
})

test.describe('the approval screen', () => {
  test('names the address of the store the agent wants to reach', async ({ page }) => {
    const creds = await login(page)
    const client = await registerClient(page, creds.store_id, creds.accessToken, {
      name: `CI consent ${Date.now()}`,
      redirect_uri: 'https://example.test/callback',
    })
    const query = new URLSearchParams({
      client_id: client.client_id,
      redirect_uri: 'https://example.test/callback',
      response_type: 'code',
      scope: 'read_products',
      code_challenge: 'w1TpKUdYE9hUAcNSeeSRFioHDxfUxuHho_JHAfZ_vDM',
      code_challenge_method: 'S256',
    })
    await page.goto(`/${creds.store_id}/oauth/authorize?${query}`)

    await expect(page.getByText('Store address')).toBeVisible({ timeout: 15_000 })
    await expect(page.locator('dd').filter({ hasText: /localhost/ })).toBeVisible()
    // Registered here, so there is no address of its own to show.
    await expect(page.getByText('Application address')).toHaveCount(0)
  })
})
