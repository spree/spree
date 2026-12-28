import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import { getCredentials } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

test.describe('admin authentication', () => {
  test('signs in via the login form and lands on the dashboard', async ({ page }) => {
    const creds = getCredentials()

    await page.goto('/login')
    await expect(page.getByText(/welcome back/i)).toBeVisible()

    await page.getByLabel(/email/i).fill(creds.admin_email)
    await page.getByLabel(/password/i).fill(creds.admin_password)
    await page.getByRole('button', { name: /^sign in$/i }).click()

    // The /_authenticated/ index resolves the active store and redirects to
    // /$storeId. We just need to leave /login.
    await expect(page).not.toHaveURL(/\/login/, { timeout: 15_000 })
    await expect(page.url()).not.toContain('/login')
  })

  test('rejects invalid credentials with an inline error', async ({ page }) => {
    await page.goto('/login')

    await page.getByLabel(/email/i).fill('admin@example.com')
    await page.getByLabel(/password/i).fill('wrong-password-123')
    await page.getByRole('button', { name: /^sign in$/i }).click()

    await expect(page.getByText(/invalid email or password/i)).toBeVisible()
    expect(page.url()).toContain('/login')
  })

  test('reaches the forgot-password page from the login form', async ({ page }) => {
    await page.goto('/login')
    await page.getByRole('link', { name: /forgot password/i }).click()

    await expect(page).toHaveURL(/\/forgot-password/)
    // The heading specifically: the route announcer's live region briefly holds
    // the same text, so a bare text match resolves to two elements.
    await expect(page.getByRole('heading', { name: 'Reset your password' })).toBeVisible()
  })

  test('confirms the reset request without revealing whether the email exists', async ({
    page,
  }) => {
    // Same confirmation for a real and an unknown email — no account enumeration.
    for (const email of ['admin@example.com', 'nobody@example.com']) {
      await page.goto('/forgot-password')
      await page.getByLabel(/email/i).fill(email)
      await page.getByRole('button', { name: /send reset link/i }).click()

      await expect(page.getByText(/check your email/i)).toBeVisible({ timeout: 15_000 })
    }
  })

  test('shows an invalid-link message when the reset token is missing', async ({ page }) => {
    await page.goto('/reset-password')

    await expect(page.getByText(/invalid reset link/i)).toBeVisible()
    await expect(page.getByRole('link', { name: /request a new reset link/i })).toBeVisible()
  })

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
})
