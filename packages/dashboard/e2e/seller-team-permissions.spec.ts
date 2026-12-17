import { resolve } from 'node:path'
import { expect, test } from '@playwright/test'
import {
  FIXTURE_PANEL_SELLER,
  FIXTURE_SELLER_PASSWORD,
  FIXTURE_SELLER_WRITER_EMAIL,
  openRowMenu,
  sellerLogin,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const railsEnv = {
  ...process.env,
  RAILS_ENV: 'test',
  DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
}

const stamp = Date.now()
const managerEmail = `e2e-team-manager-${stamp}@example.com`
const catalogEmail = `e2e-team-catalog-${stamp}@example.com`

// Two members of the panel seller, with roles built from the starter role
// table in docs/plans/6.2-seller-permissions.md: a Manager, who may run the
// team but is not an owner, and a Catalog member, who may not see it at all.
test.beforeAll(() => {
  test.setTimeout(120_000)
  runRailsBootstrap(
    `
    seller = Spree::Seller.find_by!(name: '${FIXTURE_PANEL_SELLER}')
    roles = {
      'Manager ${stamp}' => %w[read_dashboard write_orders write_fulfillments write_products read_product_types write_media
                                write_stock write_delivery_methods write_package_types write_seller_profile write_seller_team],
      'Catalog ${stamp}' => %w[read_dashboard write_products read_product_types write_media write_stock read_package_types]
    }.to_h { |name, permissions| [name, seller.roles.create!(name: name, permissions: permissions)] }
    { '${managerEmail}' => 'Manager ${stamp}', '${catalogEmail}' => 'Catalog ${stamp}' }.each do |email, role|
      user = Spree.admin_user_class.create!(email: email, password: '${FIXTURE_SELLER_PASSWORD}',
                                            password_confirmation: '${FIXTURE_SELLER_PASSWORD}')
      seller.add_user(user, roles.fetch(role))
    end
    puts({ ok: true }.to_json)
  `,
    railsEnv,
  )
})

// The panel seller's team is read by other specs, which expect it to hold
// only its owner.
test.afterAll(() => {
  runRailsBootstrap(
    `
    seller = Spree::Seller.find_by!(name: '${FIXTURE_PANEL_SELLER}')
    Spree.admin_user_class.where(email: ['${managerEmail}', '${catalogEmail}']).find_each do |user|
      seller.remove_user(user)
      user.destroy!
    end
    seller.roles.where(name: ['Manager ${stamp}', 'Catalog ${stamp}']).destroy_all
    puts({ ok: true }.to_json)
  `,
    railsEnv,
  )
})

test.describe('seller panel — team permission', () => {
  test('a member without the team permission is not offered the team page', async ({ page }) => {
    const home = await sellerLogin(page, catalogEmail)
    await page.goto(`${home}/settings`)

    // Settings lists nothing until permissions load, so wait for an entry
    // this member may open before checking Team is absent.
    await expect(page.getByRole('link', { name: /^package types/i }).first()).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByRole('link', { name: /^team/i })).toHaveCount(0)
  })

  test('a Manager sees the team but cannot remove its owner', async ({ page }) => {
    const home = await sellerLogin(page, managerEmail)
    await page.goto(`${home}/settings/team`)
    await expect(page.getByRole('heading', { name: /^your team$/i })).toBeVisible({
      timeout: 15_000,
    })

    await openRowMenu(page, FIXTURE_SELLER_WRITER_EMAIL)
    await page.getByRole('menuitem', { name: /^remove$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^remove$/i })
      .click()

    await expect(page.getByText(/you cannot remove the owner role/i)).toBeVisible({
      timeout: 15_000,
    })
    await page.reload()
    await expect(
      page.getByRole('row').filter({ hasText: FIXTURE_SELLER_WRITER_EMAIL }),
    ).toBeVisible({
      timeout: 15_000,
    })
  })
})
