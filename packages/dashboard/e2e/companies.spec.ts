import { resolve } from 'node:path'
import { expect, type Page, test } from '@playwright/test'
import {
  addListFilter,
  FIXTURE_PROMO_CUSTOMER_EMAIL,
  FIXTURE_PROMO_CUSTOMER_FULL_NAME,
  fillAddressForm,
  gotoIndex,
  login,
  openRowMenu,
  rowButton,
  saveCustomFieldOnCard,
  section,
  withCustomFieldDefinition,
} from './helpers'
import { API_GEM_DIR, runRailsBootstrap } from './rails'

const COMPANIES_PATH = (storeId: string) => `/${storeId}/companies`
const CTA = /add company/i

/** One of the detail page's cards, found by its title. */
/** A titled section of record cards, found by its heading. */
function card(page: Page, title: RegExp) {
  return page
    .locator('[data-slot="card"]')
    .filter({ has: page.locator('[data-slot="card-title"]', { hasText: title }) })
}

/** Creates a company from the list; creating opens its page. */
async function createCompany(page: Page, storeId: string, name: string) {
  await gotoIndex(page, COMPANIES_PATH(storeId), CTA)
  await page.getByRole('button', { name: CTA }).click()
  await expect(page.getByRole('heading', { name: /^new company$/i })).toBeVisible()
  await page.locator('#name').fill(name)
  await page.getByRole('button', { name: /create company/i }).click()

  await expect(page).toHaveURL(/\/companies\/[a-z]+_/, { timeout: 15_000 })
  await expect(page.getByRole('heading', { name })).toBeVisible()
}

/** Adds an address to the open company's address book through its sheet. */
async function addCompanyAddress(page: Page, label: string, address1: string) {
  await section(page, /^address book/i)
    .getByRole('button', { name: /add address/i })
    .click()
  await expect(page.getByRole('heading', { name: /^new address$/i })).toBeVisible()
  await fillAddressForm(page, {
    label,
    address1,
    city: 'Los Angeles',
    postalCode: '90001',
    // Country starts at the store's own, the United States.
    state: 'California',
  })
  await page
    .getByRole('dialog')
    .getByRole('button', { name: /^save$/i })
    .click()
}

/** Picks a status change from the open company's menu and confirms it. */
async function chooseStatusAction(page: Page, action: RegExp) {
  await page
    .getByRole('button', { name: /more actions/i })
    .first()
    .click()
  await page.getByRole('menuitem', { name: action }).click()
  await page.getByRole('dialog').getByRole('button', { name: action }).last().click()
}

test.describe('companies', () => {
  test('creates a company and requires PO numbers on its orders', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Acme ${Date.now()}`
    await createCompany(page, creds.store_id, name)

    const profile = card(page, /^company$/i)
    await profile.getByRole('switch', { name: /require a po number/i }).click()
    await profile.getByRole('button', { name: /^save$/i }).click()
    await expect(profile.getByRole('button', { name: /^save$/i })).toBeDisabled({
      timeout: 15_000,
    })

    await page.reload()
    await expect(
      card(page, /^company$/i).getByRole('switch', { name: /require a po number/i }),
    ).toBeChecked({ timeout: 15_000 })
  })

  test('adds a division under a company', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Holdings ${Date.now()}`
    await createCompany(page, creds.store_id, name)

    const subUnits = section(page, /sub-units/i)
    await expect(subUnits.getByText(/no sub-units yet/i)).toBeVisible()
    await subUnits.getByRole('button', { name: /add sub-unit/i }).click()
    const dialog = page.getByRole('dialog')
    await dialog.locator('#sub-unit-name').fill(`${name} West`)
    await dialog.getByRole('button', { name: /^create$/i }).click()

    const division = subUnits.getByRole('link', { name: new RegExp(`${name} West`) })
    await expect(division).toBeVisible({ timeout: 15_000 })
    await expect(division.getByText(/^division$/i)).toBeVisible()

    // The sub-unit is a node of its own, reached from its parent.
    await division.click()
    await expect(page.getByRole('heading', { name: `${name} West` })).toBeVisible({
      timeout: 15_000,
    })
  })

  test('adds an existing customer as a member and removes them', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Buyers ${Date.now()}`)

    const members = section(page, /^members/i)
    await members.getByRole('button', { name: /add member/i }).click()
    await page.locator('#member-email').fill(FIXTURE_PROMO_CUSTOMER_EMAIL)
    await page.getByRole('dialog').getByRole('button', { name: /^add$/i }).click()

    // Named, with the email under it.
    const member = members.getByRole('link', { name: FIXTURE_PROMO_CUSTOMER_FULL_NAME })
    await expect(member).toBeVisible({ timeout: 15_000 })
    await expect(members.getByText(FIXTURE_PROMO_CUSTOMER_EMAIL)).toBeVisible()

    await members.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /remove member/i }).click()
    await expect(page.getByRole('heading', { name: /remove this member\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /remove member/i })
      .click()

    await expect(member).toHaveCount(0, { timeout: 15_000 })
    await expect(members.getByText(/no members yet/i)).toBeVisible()
  })

  test('adds a member as a Buyer, promotes them to Admin and warns before losing the last manager', async ({
    page,
  }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Roles ${Date.now()}`)

    const members = section(page, /^members/i)
    await members.getByRole('button', { name: /add member/i }).click()
    const addDialog = page.getByRole('dialog')
    // Buyer is chosen until staff pick another role.
    await expect(addDialog.locator('#member-new-role')).toHaveText(/buyer/i)
    await page.locator('#member-email').fill(FIXTURE_PROMO_CUSTOMER_EMAIL)
    await addDialog.getByRole('button', { name: /^add$/i }).click()

    const member = members.getByRole('row', { name: new RegExp(FIXTURE_PROMO_CUSTOMER_FULL_NAME) })
    await expect(member.getByText(/^buyer$/i)).toBeVisible({ timeout: 15_000 })
    const notice = members.getByText(/no member of this company can manage its members/i)
    await expect(notice).toBeVisible()

    await member.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /change role/i }).click()
    const roleDialog = page.getByRole('dialog')
    await roleDialog.locator('#member-role').click()
    await page.getByRole('option', { name: /^admin$/i }).click()
    await roleDialog.getByRole('button', { name: /^save$/i }).click()

    await expect(member.getByText(/^admin$/i)).toBeVisible({ timeout: 15_000 })
    await expect(notice).toHaveCount(0)

    // Demoting the only member who can manage members warns first.
    await member.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /change role/i }).click()
    await roleDialog.locator('#member-role').click()
    await page.getByRole('option', { name: /^buyer$/i }).click()
    await expect(roleDialog.getByText(/only one who can manage/i)).toBeVisible()
    await roleDialog.getByRole('button', { name: /cancel/i }).click()

    await member.getByRole('button', { name: /actions/i }).click()
    await page.getByRole('menuitem', { name: /remove member/i }).click()
    await expect(
      page.getByRole('heading', { name: /remove the last member manager\?/i }),
    ).toBeVisible()
  })

  test('adds a member by picking an existing customer', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Picked Buyers ${Date.now()}`)

    const members = section(page, /^members/i)
    await members.getByRole('button', { name: /add member/i }).click()
    await page.locator('#member-customer').click()
    await page
      .getByPlaceholder(/search/i)
      .last()
      .fill(FIXTURE_PROMO_CUSTOMER_EMAIL)
    await page.getByRole('option', { name: new RegExp(FIXTURE_PROMO_CUSTOMER_FULL_NAME) }).click()
    await page.getByRole('dialog').getByRole('button', { name: /^add$/i }).click()

    await expect(members.getByRole('link', { name: FIXTURE_PROMO_CUSTOMER_FULL_NAME })).toBeVisible(
      {
        timeout: 15_000,
      },
    )
  })

  test('invites an email with no account, then revokes the invitation', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Invites ${Date.now()}`)

    const email = `e2e-company-buyer-${Date.now()}@example.com`
    const members = section(page, /^members/i)
    await members.getByRole('button', { name: /add member/i }).click()
    await page.locator('#member-email').fill(email)
    await page.getByRole('dialog').getByRole('button', { name: /^add$/i }).click()

    await expect(members.getByText(/pending invitations/i)).toBeVisible({ timeout: 15_000 })
    await expect(members.getByText(email)).toBeVisible()

    await members.getByRole('button', { name: /revoke invitation/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /revoke invitation/i })
      .click()

    await expect(members.getByText(email)).toHaveCount(0, { timeout: 15_000 })
  })

  test('requires a state when saving a company address for the United States', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Austin ${Date.now()}`)

    const addressBook = section(page, /^address book/i)
    await addressBook.getByRole('button', { name: /add address/i }).click()
    await expect(page.getByRole('heading', { name: /^new address$/i })).toBeVisible()
    await fillAddressForm(page, {
      address1: '1 Test Street',
      city: 'Austin',
      postalCode: '78701',
    })
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^save$/i })
      .click()

    await expect(page.getByText(/state \/ province (is required|can't be blank)/i)).toBeVisible({
      timeout: 15_000,
    })
    await expect(addressBook.getByText('1 Test Street')).toHaveCount(0)
  })

  test('adds, edits, promotes to default and deletes addresses', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Depots ${Date.now()}`)

    const addressBook = section(page, /^address book/i)
    await expect(addressBook.getByText(/no addresses yet/i)).toBeVisible()
    await addCompanyAddress(page, 'Main warehouse', '400 Dock Rd')
    await expect(addressBook.getByText('400 Dock Rd')).toBeVisible({ timeout: 15_000 })

    await addressBook.getByRole('button', { name: /open actions/i }).click()
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    await expect(page.getByRole('heading', { name: /^edit address$/i })).toBeVisible()
    await fillAddressForm(page, { label: 'North warehouse' })
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(addressBook.getByText('North warehouse')).toBeVisible({ timeout: 15_000 })

    // A new address is saved as both defaults, so adding a second takes them
    // over and leaves the first to be promoted back.
    await addCompanyAddress(page, 'Dock 2', '500 Pier Ave')
    const first = addressBook.getByRole('row').filter({ hasText: '400 Dock Rd' })
    const second = addressBook.getByRole('row').filter({ hasText: '500 Pier Ave' })
    await expect(second.getByText(/^default shipping$/i)).toBeVisible({ timeout: 15_000 })
    await expect(first.getByText(/^default shipping$/i)).toHaveCount(0)
    await first.getByRole('button', { name: /open actions/i }).click()
    await page.getByRole('menuitem', { name: /set as default shipping/i }).click()
    await expect(first.getByText(/^default shipping$/i)).toBeVisible({ timeout: 15_000 })
    await expect(second.getByText(/^default shipping$/i)).toHaveCount(0)

    await second.getByRole('button', { name: /open actions/i }).click()
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await expect(page.getByRole('heading', { name: /delete this address\?/i })).toBeVisible()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(addressBook.getByText('500 Pier Ave')).toHaveCount(0, { timeout: 15_000 })
    await expect(addressBook.getByText('400 Dock Rd')).toBeVisible()
  })

  // A division ships to the sites it inherits, but they stay its parent's to
  // change: the row names where it comes from and offers no actions.
  test("shows a parent's address on a division as inherited and read-only", async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Parent ${Date.now()}`
    await createCompany(page, creds.store_id, name)
    await addCompanyAddress(page, 'Headquarters', '1 Main St')
    await expect(section(page, /^address book/i).getByText('1 Main St')).toBeVisible({
      timeout: 15_000,
    })

    const subUnits = section(page, /sub-units/i)
    await subUnits.getByRole('button', { name: /add sub-unit/i }).click()
    await page.getByRole('dialog').locator('#sub-unit-name').fill(`${name} West`)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^create$/i })
      .click()
    await subUnits.getByRole('link', { name: new RegExp(`${name} West`) }).click()
    await expect(page.getByRole('heading', { name: `${name} West` })).toBeVisible({
      timeout: 15_000,
    })

    const addressBook = section(page, /^address book/i)
    await expect(addressBook.getByText('1 Main St')).toBeVisible({ timeout: 15_000 })
    await expect(addressBook.getByText(`Inherited from ${name}`)).toBeVisible()
    await expect(addressBook.getByRole('button', { name: /open actions/i })).toHaveCount(0)
  })

  // The document goes to private storage: a PDF is refused by the public
  // allowlist, so this fails if the field ever uploads publicly again.
  test('adds a tax exemption certificate with a PDF document', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Exempt ${Date.now()}`)

    const certificates = section(page, /exemption certificates/i)
    await certificates.getByRole('button', { name: /add certificate/i }).click()
    const sheet = page.getByRole('dialog')
    await expect(sheet.getByText(/add exemption certificate/i)).toBeVisible()

    const certificateNumber = `RESALE-${Date.now()}`
    await sheet.locator('#certificate_number').fill(certificateNumber)
    await sheet.locator('#tax_exemption_reason_id').click()
    await page.getByRole('option', { name: /^resale$/i }).click()
    await sheet.locator('input[type="file"]').setInputFiles({
      name: 'certificate.pdf',
      mimeType: 'application/pdf',
      buffer: Buffer.from('%PDF-1.4\n%%EOF\n'),
    })

    // Creating mid-upload would save the certificate without its document.
    await expect(sheet.getByText(/attached file/i)).toBeVisible({ timeout: 30_000 })
    await sheet.getByRole('button', { name: /^create$/i }).click()

    await expect(certificates.getByText(certificateNumber)).toBeVisible({ timeout: 15_000 })
    await expect(certificates.getByRole('button', { name: /certificate\.pdf/i })).toBeVisible()
  })

  // Certificates point at the store's own reasons: the picker offers the
  // active ones only, and renaming a reason renames it on every certificate.
  test('picks a tax exemption reason the store added', async ({ page }) => {
    const creds = await login(page)
    const suffix = Date.now()
    const offered = `E2E Diplomatic ${suffix}`
    const retired = `E2E Retired ${suffix}`
    const renamed = `E2E Embassy ${suffix}`
    const reasons = card(page, /^tax exemption reasons$/i)

    await page.goto(`/${creds.store_id}/settings/taxes/exemption-reasons`)
    for (const [name, code] of [
      [offered, `DIPLOMATIC_${suffix}`],
      [retired, `RETIRED_${suffix}`],
    ]) {
      await reasons.getByRole('button', { name: /add reason/i }).click()
      await page.locator('#reason-name').fill(name)
      await page.locator('#reason-code').fill(code)
      await page
        .getByRole('dialog')
        .getByRole('button', { name: /^create$/i })
        .click()
      await expect(reasons.getByText(name)).toBeVisible({ timeout: 15_000 })
    }
    await openRowMenu(page, retired)
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    await page.getByRole('switch', { name: /available on new records/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(
      reasons
        .getByRole('row')
        .filter({ hasText: retired })
        .getByText(/^inactive$/i),
    ).toBeVisible({ timeout: 15_000 })

    await createCompany(page, creds.store_id, `E2E Consulate ${suffix}`)
    const certificates = section(page, /exemption certificates/i)
    await certificates.getByRole('button', { name: /add certificate/i }).click()
    const sheet = page.getByRole('dialog')
    const certificateNumber = `DIP-${suffix}`
    await sheet.locator('#certificate_number').fill(certificateNumber)
    await sheet.locator('#tax_exemption_reason_id').click()
    await expect(page.getByRole('option', { name: retired })).toHaveCount(0)
    await page.getByRole('option', { name: offered }).click()
    await sheet.getByRole('button', { name: /^create$/i }).click()

    await expect(certificates.getByText(certificateNumber)).toBeVisible({ timeout: 15_000 })
    await expect(certificates.getByText(offered)).toBeVisible()

    const companyUrl = page.url()
    await page.goto(`/${creds.store_id}/settings/taxes/exemption-reasons`)
    await openRowMenu(page, offered)
    await page.getByRole('menuitem', { name: /^edit$/i }).click()
    await page.locator('#reason-name').fill(renamed)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(reasons.getByText(renamed)).toBeVisible({ timeout: 15_000 })

    await page.goto(companyUrl)
    await expect(certificates.getByText(renamed).first()).toBeVisible({ timeout: 15_000 })
  })

  test('approves a company a customer registered, and denies another', async ({ page }) => {
    test.setTimeout(120_000)
    const stamp = Date.now()
    const { approved, denied } = JSON.parse(
      runRailsBootstrap(
        `
        store = Spree::Store.default
        # Set in memory: other files share this store.
        store.preferred_company_registration = true
        register = lambda do |name, email|
          customer = store.customers.create!(email: email, password: 'password123', password_confirmation: 'password123')
          tax_identifiers = [{ kind: 'gb_vat', value: 'GB123456789' }]
          Spree::Companies::Register.call(store: store, customer: customer, name: name, tax_identifiers: tax_identifiers).value.prefixed_id
        end
        puts({
          approved: register.call('E2E Waiting ${stamp}', 'waiting-${stamp}@example.com'),
          denied: register.call('E2E Unwanted ${stamp}', 'unwanted-${stamp}@example.com')
        }.to_json)
      `,
        {
          ...process.env,
          RAILS_ENV: 'test',
          DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
        },
      ),
    )
    const creds = await login(page)

    await page.goto(`${COMPANIES_PATH(creds.store_id)}/${approved}`)
    await expect(page.getByText(/^pending$/i)).toBeVisible({ timeout: 15_000 })
    // The number the business gave when it registered, marked as its own.
    const registrations = section(page, /^tax registration/i)
    await expect(registrations.getByText('GB123456789')).toBeVisible({ timeout: 15_000 })
    await expect(registrations.getByText(/entered by the customer/i)).toBeVisible()
    // Nobody has opened the confirmation link; staff can approve all the same.
    const unconfirmed = page.getByText(/hasn.t confirmed their email address/i)
    await expect(unconfirmed).toBeVisible()
    await page.getByRole('button', { name: /^approve$/i }).click()
    await expect(page.getByText(/^active$/i)).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /^approve$/i })).toHaveCount(0)
    await expect(unconfirmed).toBeVisible()
    await expect(page.getByText(/you can still approve it/i)).toHaveCount(0)

    // An account that hasn't confirmed its address is invited, not added.
    const members = section(page, /^members/i)
    await members.getByRole('button', { name: /add member/i }).click()
    await page.locator('#member-email').fill(`unwanted-${stamp}@example.com`)
    await page.getByRole('dialog').getByRole('button', { name: /^add$/i }).click()
    await expect(members.getByText(/pending invitations/i)).toBeVisible({ timeout: 15_000 })
    await expect(members.getByText(`unwanted-${stamp}@example.com`)).toBeVisible()

    await page.goto(`${COMPANIES_PATH(creds.store_id)}/${denied}`)
    await expect(page.getByText(/^pending$/i)).toBeVisible({ timeout: 15_000 })
    await chooseStatusAction(page, /^deny$/i)
    await expect(page.getByText(/^denied$/i)).toBeVisible({ timeout: 15_000 })
  })

  test('finds a certificate a customer sent and accepts it', async ({ page }) => {
    test.setTimeout(120_000)
    const stamp = Date.now()
    const name = `E2E Exempt ${stamp}`
    const number = `EX-${stamp}`
    const { company } = JSON.parse(
      runRailsBootstrap(
        `
        store = Spree::Store.default
        customer = store.customers.create!(email: 'exempt-${stamp}@example.com', password: 'password123', password_confirmation: 'password123')
        company = store.companies.create!(name: '${name}', kind: 'company', status: 'active')
        reason = store.tax_exemption_reasons.active.first || store.tax_exemption_reasons.create!(name: 'E2E Resale ${stamp}', code: 'e2e-${stamp}')
        result = Spree::TaxExemptionCertificates::Submit.call(
          company: company, customer: customer,
          attributes: { certificate_number: '${number}', tax_exemption_reason: reason }
        )
        raise result.error.to_s unless result.success?
        puts({ company: company.prefixed_id }.to_json)
      `,
        {
          ...process.env,
          RAILS_ENV: 'test',
          DATABASE_URL: `sqlite3:${resolve(API_GEM_DIR, 'spec/dummy/db/spree_test_e2e.sqlite3')}`,
        },
      ),
    )
    const creds = await login(page)
    await gotoIndex(page, COMPANIES_PATH(creds.store_id), CTA)
    await addListFilter(page, /certificates to review/i, /waiting for review/i)
    await rowButton(page, name).click()
    await expect(page).toHaveURL(new RegExp(company), { timeout: 15_000 })

    const certificates = section(page, /exemption certificates/i)
    await expect(certificates.getByText('1 to review')).toBeVisible({ timeout: 15_000 })
    const row = certificates.getByRole('row').filter({ hasText: number })
    await expect(row.getByText(/sent by the customer/i)).toBeVisible()
    await openRowMenu(page, number)
    await page.getByRole('menuitem', { name: /^accept$/i }).click()
    await expect(certificates.getByText('1 to review')).toHaveCount(0, { timeout: 15_000 })
    await expect(row.getByText(/awaiting review/i)).toHaveCount(0)
  })

  test('suspends, reactivates and closes a company', async ({ page }) => {
    const creds = await login(page)
    await createCompany(page, creds.store_id, `E2E Lapsed ${Date.now()}`)
    await expect(page.getByText(/^active$/i)).toBeVisible()

    await chooseStatusAction(page, /^suspend$/i)
    await expect(page.getByText(/^suspended$/i)).toBeVisible({ timeout: 15_000 })

    await page.getByRole('button', { name: /^reactivate$/i }).click()
    await expect(page.getByText(/^active$/i)).toBeVisible({ timeout: 15_000 })

    await chooseStatusAction(page, /^close$/i)
    await expect(page.getByText(/^closed$/i)).toBeVisible({ timeout: 15_000 })
  })

  test('deletes a company from the list', async ({ page }) => {
    const creds = await login(page)
    const name = `E2E Dissolved ${Date.now()}`
    await createCompany(page, creds.store_id, name)

    await gotoIndex(page, COMPANIES_PATH(creds.store_id), CTA)
    await openRowMenu(page, name)
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()

    await expect(rowButton(page, name)).toHaveCount(0, { timeout: 15_000 })
  })

  test('records a custom field on the company', async ({ page }) => {
    const creds = await login(page)
    await withCustomFieldDefinition(page, creds, 'company', async (label) => {
      await createCompany(page, creds.store_id, `E2E Custom Field Co ${Date.now()}`)
      await saveCustomFieldOnCard(page, label, 'Key account')
    })
  })
})
