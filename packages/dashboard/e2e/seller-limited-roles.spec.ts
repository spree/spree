import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import { FIXTURE_PANEL_SELLER, FIXTURE_SELLER_PASSWORD, sellerLogin } from './helpers'
import { categorizationCard, mediaCard, pricesCard, variantsCard } from './products-helpers'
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

// Ships parcels without being able to reprice the order: no `write_orders`.
const PACKER_PERMISSIONS = 'read_dashboard read_orders write_fulfillments'

type RoleName = keyof typeof ROLES | 'Packer'

const MEMBERS: Record<RoleName, string> = {
  ...Object.fromEntries(Object.entries(ROLES).map(([name, role]) => [name, role.permissions])),
  Packer: PACKER_PERMISSIONS,
} as Record<RoleName, string>

const emailFor = (role: RoleName) => `e2e-${role.toLowerCase()}-${stamp}@example.com`

// One placed, paid parcel each: the first is only read, the second is shipped.
const PRODUCTS = { read: `Limited roles read ${stamp}`, ship: `Limited roles ship ${stamp}` }
let orders: Record<keyof typeof PRODUCTS, string>

test.beforeAll(() => {
  test.setTimeout(120_000)
  const rows = Object.entries(MEMBERS)
    .map(
      ([name, permissions]) =>
        `['${name} ${stamp}', '${emailFor(name as RoleName)}', %w[${permissions}]]`,
    )
    .join(',\n')
  const products = Object.entries(PRODUCTS)
    .map(([key, name]) => `['${key}', '${name}']`)
    .join(', ')
  const output = runRailsBootstrap(
    `
    seller = Spree::Seller.find_by!(name: '${FIXTURE_PANEL_SELLER}')
    [${rows}].each do |name, email, permissions|
      role = seller.roles.create!(name: name, permissions: permissions)
      user = Spree.admin_user_class.create!(email: email, password: '${FIXTURE_SELLER_PASSWORD}',
                                            password_confirmation: '${FIXTURE_SELLER_PASSWORD}')
      seller.add_user(user, role)
    end

    store = seller.store
    Spree::Current.store = store
    currency = store.default_currency
    location = seller.stock_locations.first ||
               seller.stock_locations.create!(store: store, name: 'Limited roles ${stamp}', active: true,
                                              address1: '1 Main Street', city: 'New York', zipcode: '10118',
                                              country_code: 'US', state_code: 'NY')
    delivery_method = Spree::DeliveryMethod.create!(
      store: store, name: 'Limited roles ${stamp}', code: 'E2E_LIMITED_ROLES_${stamp}',
      fulfillment_provider: 'Spree::FulfillmentProvider::Manual',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
    )
    payment_method = Spree::Gateway::Bogus.create!(store: store, name: 'Limited roles card ${stamp}', active: true)
    address = { first_name: 'John', last_name: 'Doe', address1: '10 Lovely Street', city: 'New York',
                country_code: 'US', state_code: 'NY', postal_code: '10118', phone: '555-555-0199' }

    # A placed order, paid in full, with one parcel on the shelf and not shipped.
    orders = [${products}].to_h do |key, name|
      product = Spree::Product.create!(store: store, seller: seller, channels: [store.default_channel], name: name,
                                       sku: name.parameterize.upcase, status: 'active',
                                       prices: [{ currency: currency, amount: 10 }])
      variant = product.default_variant
      location.stock_levels.where(variant: variant).first_or_create!.update!(count_on_hand: 10)
      if key == 'read'
        Spree::Media.create!(viewable: product, attachment: {
          io: Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg').open, filename: 'thinking-cat.jpg'
        })
      end

      order = Spree::Order.create!(store: store, seller: seller, currency: currency, email: "buyer-#{key}-${stamp}@example.com",
                                   bill_address: Spree::Address.new(address), ship_address: Spree::Address.new(address))
      line_item = order.line_items.create!(variant: variant, quantity: 1, price: 10, currency: currency, seller: seller)
      fulfillment = order.fulfillments.create!(stock_location: location, cost: 10)
      fulfillment.delivery_rates.create!(delivery_method: delivery_method, cost: 10, selected: true)
      fulfillment.fulfillment_items.create!(order: order, line_item: line_item, variant: variant, quantity: 1,
                                            status: 'on_hand')
      order.recalculate_totals!
      card = Spree::CreditCard.create!(payment_method: payment_method, name: 'Spree Commerce', number: '4111111111111111',
                                       cc_type: 'visa', month: 12, year: 1.year.from_now.year, verification_value: 123)
      order.payments.create!(payment_method: payment_method, source: card, amount: order.total, status: 'completed')
      order.update_columns(status: 'placed', completed_at: Time.current, payment_total: order.total,
                           payment_status: 'paid', fulfillment_status: 'unfulfilled')
      [key, order.prefixed_id]
    end
    puts({ orders: orders }.to_json)
  `,
    railsEnv,
  )
  orders = JSON.parse(output).orders
})

// The panel seller's team is read by other specs, which expect only its owner.
test.afterAll(() => {
  const emails = Object.keys(MEMBERS).map((role) => `'${emailFor(role as RoleName)}'`)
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

    // A listing opens for reading: shown, but nothing in it can be changed.
    await page.getByText(PRODUCTS.read, { exact: true }).first().click()
    await expect(page.locator('#product-name')).toHaveValue(PRODUCTS.read, { timeout: 15_000 })
    await expect(page.locator('#product-name')).toBeDisabled()
    await expect(page.getByRole('button', { name: /^save$/i })).toHaveCount(0)

    // Its variant's details open, every field off, and close again.
    const variants = variantsCard(page)
    await expect(variants.getByRole('button', { name: /^bulk edit$/i })).toHaveCount(0)
    await expect(variants.getByRole('button', { name: /^add option$/i })).toBeDisabled()
    await expect(variants.getByRole('textbox', { name: /^sku$/i })).toBeDisabled()
    await variants.getByRole('button', { name: /^edit limited-roles-read/i }).click()
    const sheet = page.getByRole('dialog')
    await expect(
      sheet.getByRole('heading', { name: /^edit variant — limited-roles-read/i }),
    ).toBeVisible()
    await expect(sheet.getByLabel(/^barcode$/i)).toBeDisabled()
    await expect(sheet.getByRole('button', { name: /^cancel$/i })).toHaveCount(0)
    await sheet.getByRole('button', { name: /^done$/i }).click()
    await expect(sheet).toHaveCount(0)

    // Prices are shown in any currency the member picks, never edited.
    const prices = pricesCard(page)
    await expect(prices.getByRole('textbox', { name: /^price for /i }).first()).toBeDisabled()
    const currency = prices.getByRole('combobox')
    await expect(currency).toBeEnabled()
    await currency.click()
    await page.getByRole('option').nth(1).click()
    await expect(prices.getByRole('textbox', { name: /^price for /i }).first()).toBeDisabled()

    // The sidebar is read-only too.
    await expect(categorizationCard(page).getByRole('combobox').first()).toBeDisabled()

    // Media is shown, never edited: no upload, no editor, no menu to remove it.
    const media = mediaCard(page)
    const tile = media.locator('[data-slot="media-thumbnail"]')
    await expect(tile).toHaveCount(1)
    await expect(media.getByText(/drag & drop media here/i)).toHaveCount(0)
    await expect(media.locator('input[type="file"]')).toHaveCount(0)
    await expect(media.getByRole('button', { name: /add video link/i })).toHaveCount(0)
    await tile.click()
    await tile.click({ button: 'right' })
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await expect(page.getByRole('menuitem', { name: /^remove$/i })).toHaveCount(0)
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

test.describe('seller panel — order page under limited roles', () => {
  async function openOrder(page: Page, role: RoleName, order: keyof typeof PRODUCTS) {
    const home = await sellerLogin(page, emailFor(role))
    await page.goto(`${home}/orders/${orders[order]}`)
    await expect(page.getByText(PRODUCTS[order]).first()).toBeVisible({ timeout: 15_000 })
  }

  /**
   * The labels in the menu behind `trigger`, closed again afterwards. The
   * parcel's own menu comes first; a delivery under it has another.
   */
  async function menuItems(page: Page, trigger: string): Promise<string[]> {
    await page.getByRole('button', { name: trigger, exact: true }).first().click()
    const menu = page.getByRole('menu')
    await expect(menu).toBeVisible()
    const labels = (await menu.getByRole('menuitem').allInnerTexts()).map((text) => text.trim())
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    return labels
  }

  test('a Finance member reads an order without being offered to change it', async ({ page }) => {
    const forbidden = collectForbidden(page)
    await openOrder(page, 'Finance', 'read')

    expect(await menuItems(page, 'More actions')).not.toContain('Cancel order')
    const parcelActions = await menuItems(page, 'Actions')
    expect(parcelActions).toContain('Print packing slip')
    expect(parcelActions).not.toContain('Edit')
    expect(parcelActions).not.toContain('Split')

    await expect(page.getByRole('button', { name: 'Mark as fulfilled' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: 'Edit', exact: true })).toHaveCount(0)
    for (const create of ['New return', 'New claim']) {
      await expect(page.getByRole('button', { name: create })).toHaveCount(0)
      await expect(page.getByRole('link', { name: create })).toHaveCount(0)
    }
    expect(forbidden).toEqual([])
  })

  test('an Orders member is offered to cancel the order and ship its parcel', async ({ page }) => {
    await openOrder(page, 'Orders', 'read')

    expect(await menuItems(page, 'More actions')).toContain('Cancel order')
    await expect(page.getByRole('button', { name: 'Mark as fulfilled' })).toBeVisible()
  })

  test('a Packer ships the whole parcel without changing what it holds', async ({ page }) => {
    const forbidden = collectForbidden(page)
    await openOrder(page, 'Packer', 'ship')

    const parcelActions = await menuItems(page, 'Actions')
    expect(parcelActions).not.toContain('Edit')
    expect(parcelActions).not.toContain('Split')
    expect(await menuItems(page, 'More actions')).not.toContain('Cancel order')

    await page.getByRole('button', { name: 'Mark as fulfilled' }).click()
    await expect(page.getByRole('checkbox', { name: `Ship ${PRODUCTS.ship}` })).toBeDisabled()
    await expect(
      page.getByRole('spinbutton', { name: `Quantity to ship of ${PRODUCTS.ship}` }),
    ).toBeDisabled()

    await page.getByRole('button', { name: 'Fulfill items' }).click()
    await expect(page.getByRole('button', { name: 'Fulfill items' })).toHaveCount(0, {
      timeout: 15_000,
    })
    await expect(page.getByText('Fulfilled', { exact: true }).first()).toBeVisible()
    await expect(page.getByRole('button', { name: 'Mark as fulfilled' })).toHaveCount(0)
    expect(forbidden).toEqual([])
  })
})
