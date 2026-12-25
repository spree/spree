import { expect, test } from '@playwright/test'
import { adminRequest, login } from './helpers'

const STOREFRONT_PATH = (storeId: string) => `/${storeId}/settings/storefront`

type StorefrontSettings = {
  storefront_url: string | null
  storefront_access: string
  company_registration: boolean
  auto_approve_companies: boolean
  require_customer_email_confirmation: boolean
  seller_pages: boolean
  guest_checkout: boolean
  always_include_confirm_step: boolean
  company_field_enabled: boolean
  address_requires_phone: boolean
}

// Every test changes the one shared store, so they run in order and put each
// setting back afterwards.
test.describe.configure({ mode: 'serial' })

test.describe('storefront & checkout settings', () => {
  test('saves storefront access, checkout and address settings', async ({ page }) => {
    const creds = await login(page)
    const original = await adminRequest<StorefrontSettings>(page, creds, 'get', '/store')

    try {
      await adminRequest(page, creds, 'patch', '/store', { company_registration: false })
      await page.goto(STOREFRONT_PATH(creds.store_id))
      const access = page.locator('#store-storefront-access')
      const guestCheckout = page.getByRole('switch', { name: /^guest checkout/i })
      const approveCompanies = page.getByRole('switch', { name: /^approve new companies/i })
      const companyRegistration = page.getByRole('switch', { name: /^company registration/i })
      const confirmEmail = page.getByRole('switch', { name: /^require customers to confirm/i })
      const sellerPages = page.getByRole('switch', { name: /^seller pages/i })
      const companyField = page.getByRole('switch', { name: /^company field/i })
      const save = page.getByRole('button', { name: /^save$/i })
      await expect(access).toBeVisible({ timeout: 15_000 })

      await access.click()
      await page.getByRole('option', { name: /^prices hidden/i }).click()
      // Approval is only asked about once customers can register companies.
      await expect(approveCompanies).toHaveCount(0)
      await companyRegistration.click()
      await approveCompanies.click()
      await confirmEmail.click()
      await sellerPages.click()
      await guestCheckout.click()
      await companyField.click()
      const saved = page.waitForResponse(
        (response) =>
          response.request().method() === 'PATCH' &&
          new URL(response.url()).pathname.endsWith('/admin/storefront'),
      )
      await save.click()
      expect((await saved).ok()).toBe(true)
      await expect(page.getByText(/store settings updated/i)).toBeVisible({ timeout: 15_000 })
      await expect(save).toBeDisabled()

      await page.reload()
      await expect(access).toContainText(/prices hidden/i, { timeout: 15_000 })
      await expect(companyRegistration).toHaveAttribute('aria-checked', 'true')
      await expect(approveCompanies).toHaveAttribute(
        'aria-checked',
        String(!original.auto_approve_companies),
      )
      await expect(confirmEmail).toHaveAttribute(
        'aria-checked',
        String(!original.require_customer_email_confirmation),
      )
      await expect(sellerPages).toHaveAttribute('aria-checked', String(!original.seller_pages))
      await expect(guestCheckout).toHaveAttribute('aria-checked', String(!original.guest_checkout))
      await expect(companyField).toHaveAttribute(
        'aria-checked',
        String(!original.company_field_enabled),
      )
    } finally {
      await adminRequest(page, creds, 'patch', '/store', {
        storefront_access: original.storefront_access,
        company_registration: original.company_registration,
        auto_approve_companies: original.auto_approve_companies,
        require_customer_email_confirmation: original.require_customer_email_confirmation,
        seller_pages: original.seller_pages,
        guest_checkout: original.guest_checkout,
        company_field_enabled: original.company_field_enabled,
      })
    }
  })

  test('keeps a setting someone else changed while the page was open', async ({ page }) => {
    const creds = await login(page)
    const original = await adminRequest<StorefrontSettings>(page, creds, 'get', '/store')

    try {
      await adminRequest(page, creds, 'patch', '/store', { seller_pages: false })
      await page.goto(STOREFRONT_PATH(creds.store_id))
      const companyField = page.getByRole('switch', { name: /^company field/i })
      await expect(companyField).toBeVisible({ timeout: 15_000 })

      await adminRequest(page, creds, 'patch', '/store', { seller_pages: true })
      await companyField.click()
      await page.getByRole('button', { name: /^save$/i }).click()
      await expect(page.getByText(/store settings updated/i)).toBeVisible({ timeout: 15_000 })

      const saved = await adminRequest<StorefrontSettings>(page, creds, 'get', '/store')
      expect(saved.seller_pages).toBe(true)
      expect(saved.company_field_enabled).toBe(!original.company_field_enabled)
    } finally {
      await adminRequest(page, creds, 'patch', '/store', {
        seller_pages: original.seller_pages,
        company_field_enabled: original.company_field_enabled,
      })
    }
  })

  // The URL is set through the connect sheet, which also allows its origin, so
  // the page only shows it and opens that sheet.
  test('shows the storefront URL and opens the connect sheet', async ({ page }) => {
    const creds = await login(page)
    const store = await adminRequest<StorefrontSettings>(page, creds, 'get', '/store')
    await page.goto(STOREFRONT_PATH(creds.store_id))

    const button = page.getByRole('button', {
      name: store.storefront_url ? /^change$/i : /^connect$/i,
    })
    await expect(button).toBeVisible({ timeout: 15_000 })
    if (store.storefront_url) {
      await expect(page.getByRole('link', { name: store.storefront_url })).toBeVisible()
    } else {
      await expect(page.getByText(/not connected yet/i)).toBeVisible()
    }

    await button.click()
    await expect(page.getByRole('heading', { name: /connect your storefront/i })).toBeVisible()
  })

  test('is listed in the settings navigation, and off the store page', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`/${creds.store_id}/settings/store`)
    await page.getByRole('link', { name: /^storefront & checkout$/i }).click()
    await expect(page.getByRole('heading', { name: /^storefront & checkout$/i })).toBeVisible({
      timeout: 15_000,
    })

    // These settings live here only: the store page no longer carries them.
    await page.goto(`/${creds.store_id}/settings/store`)
    await expect(page.locator('#store-name')).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('switch', { name: /^guest checkout/i })).toHaveCount(0)
    await expect(page.getByText(/^storefront access$/i)).toHaveCount(0)
  })
})
