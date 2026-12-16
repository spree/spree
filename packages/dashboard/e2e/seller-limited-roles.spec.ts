import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_PANEL_SELLER, FIXTURE_SELLER_PASSWORD, sellerLogin } from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const stamp = Date.now()

// The starter roles from docs/plans/6.2-seller-permissions.md, each with the
// pages its rail offers and the ones it must not.
const ROLES = {
  Manager: {
    permissions: `read_dashboard write_orders write_fulfillments write_products read_product_types write_media
                  write_stock write_delivery_methods write_package_types write_seller_profile write_seller_team`,
    pages: [
      'products',
      'orders',
      'invoices',
      'settings',
      'settings/team',
      'settings/stock-locations',
      'settings/delivery-methods',
      'settings/package-types',
      'settings/profile',
      'onboarding',
    ],
    hidden: ['Earnings', 'Payouts'],
  },
  Catalog: {
    permissions:
      'read_dashboard write_products read_product_types write_media write_stock read_package_types',
    pages: ['products', 'settings', 'settings/stock-locations', 'settings/package-types'],
    hidden: ['Orders', 'Invoices', 'Earnings', 'Payouts', 'Onboarding'],
  },
  Orders: {
    permissions:
      'read_dashboard write_orders write_fulfillments read_products read_stock read_package_types',
    pages: [
      'products',
      'orders',
      'invoices',
      'settings',
      'settings/stock-locations',
      'settings/package-types',
    ],
    hidden: ['Earnings', 'Payouts', 'Onboarding'],
  },
  Finance: {
    permissions: 'read_dashboard read_orders read_seller_earnings',
    pages: ['orders', 'invoices', 'earnings', 'payouts'],
    hidden: ['Products', 'Settings', 'Onboarding'],
  },
} as const

type RoleName = keyof typeof ROLES

const emailFor = (role: RoleName) => `e2e-${role.toLowerCase()}-${stamp}@example.com`

test.beforeAll(() => {
  test.setTimeout(120_000)
  const rows = Object.entries(ROLES)
    .map(
      ([name, { permissions }]) =>
        `['${name} ${stamp}', '${emailFor(name as RoleName)}', %w[${permissions}]]`,
    )
    .join(',\n')
  runRailsBootstrap(
    `
    seller = Spree::Seller.find_by!(name: '${FIXTURE_PANEL_SELLER}')
    [${rows}].each do |name, email, permissions|
      role = seller.roles.create!(name: name, permissions: permissions)
      user = Spree.admin_user_class.create!(email: email, password: '${FIXTURE_SELLER_PASSWORD}',
                                            password_confirmation: '${FIXTURE_SELLER_PASSWORD}')
      seller.add_user(user, role)
    end
    puts({ ok: true }.to_json)
  `,
    railsEnv,
  )
})

// The panel seller's team is read by other specs, which expect only its owner.
test.afterAll(() => {
  const emails = Object.keys(ROLES).map((role) => `'${emailFor(role as RoleName)}'`)
  runRailsBootstrap(
    `
    seller = Spree::Seller.find_by!(name: '${FIXTURE_PANEL_SELLER}')
    Spree.admin_user_class.where(email: [${emails.join(', ')}]).find_each do |user|
      seller.remove_user(user)
      user.destroy!
    end
    seller.roles.where("name LIKE ?", "% ${stamp}").destroy_all
    puts({ ok: true }.to_json)
  `,
    railsEnv,
  )
})

/** Every Seller API answer of 403 the page receives, by path. */
function collectForbidden(page: Page): string[] {
  const forbidden: string[] = []
  page.on('response', (response) => {
    if (response.status() === 403 && response.url().includes('/api/v3/seller/')) {
      forbidden.push(new URL(response.url()).pathname)
    }
  })
  return forbidden
}

test.describe('seller panel — starter roles', () => {
  for (const [role, { pages, hidden }] of Object.entries(ROLES)) {
    test(`a ${role} member opens every page offered and nothing answers 403`, async ({ page }) => {
      test.setTimeout(120_000)
      const forbidden = collectForbidden(page)
      const home = await sellerLogin(page, emailFor(role as RoleName))

      // Lands on a page they can open.
      await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible({ timeout: 15_000 })

      const rail = page.getByRole('navigation').first()
      for (const label of hidden) {
        await expect(rail.getByRole('link', { name: new RegExp(`^${label}`, 'i') })).toHaveCount(0)
      }

      for (const path of pages) {
        await page.goto(`${home}/${path}`)
        await page.waitForLoadState('networkidle')
        await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible({
          timeout: 15_000,
        })
      }

      expect(forbidden).toEqual([])
    })
  }

  test('an Orders member reads products without being offered to change them', async ({ page }) => {
    const home = await sellerLogin(page, emailFor('Orders'))
    await page.goto(`${home}/products`)
    await page.waitForLoadState('networkidle')

    await expect(page.getByRole('link', { name: /add product/i })).toHaveCount(0)
    await expect(page.getByRole('button', { name: /add product/i })).toHaveCount(0)
  })

  test('a Manager sees the team but is not offered owner-only actions', async ({ page }) => {
    const home = await sellerLogin(page, emailFor('Manager'))
    await page.goto(`${home}/settings/team`)
    await expect(page.getByRole('heading', { name: /^your team$/i })).toBeVisible({
      timeout: 15_000,
    })

    await expect(page.getByRole('button', { name: /invite/i })).toHaveCount(0)
  })
})
