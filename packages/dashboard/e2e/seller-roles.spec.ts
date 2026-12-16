import { request as apiRequest, expect, type Page, test } from '@playwright/test'
import {
  adminRequest,
  deleteSeededRecords,
  type E2ELoginSession,
  escapeRegex,
  FIXTURE_LEDGER_SELLER,
  invitationAcceptancePath,
  login,
  SELLER_PANEL,
  seedRecord,
} from './helpers'

const ROLES_PATH = (storeId: string) => `/${storeId}/settings/roles?tab=sellers`

function unique(prefix: string) {
  return `${prefix} ${Date.now()}-${Math.random().toString(36).slice(2, 6)}`
}

/** A seller with one member, its owner. */
async function sellerWithMember(page: Page, session: E2ELoginSession) {
  const seller = await seedRecord(page, session, '/sellers', { name: unique('E2E Roles Seller') })
  const email = await addOwner(page, session, seller.id)
  return { seller, email }
}

/** Adds an owner to a seller: an invitation, accepted through the Seller API. */
async function addOwner(page: Page, session: E2ELoginSession, sellerId: string) {
  const email = `e2e-seller-member-${Date.now()}-${Math.random().toString(36).slice(2, 6)}@example.com`
  const invitation = await adminRequest<{ id: string }>(
    page,
    session,
    'post',
    `/sellers/${sellerId}/invitations`,
    { email },
  )
  const acceptance = new URL(
    await invitationAcceptancePath(
      page,
      session,
      `/api/v3/admin/sellers/${sellerId}/invitations/${invitation.id}`,
    ),
    'http://localhost',
  )
  // Accepting signs the invitee in, so it runs in a request context of its own.
  const invitee = await apiRequest.newContext()
  try {
    const accepted = await invitee.post(
      `${SELLER_PANEL}/api/v3/seller/auth/invitations/${invitation.id}/accept`,
      {
        data: {
          token: acceptance.searchParams.get('token'),
          password: 'e2e-password-123',
          password_confirmation: 'e2e-password-123',
          first_name: 'Robin',
          last_name: 'Member',
        },
      },
    )
    expect(accepted.ok(), await accepted.text()).toBeTruthy()
  } finally {
    await invitee.dispose()
  }
  return email
}

test.describe('seller roles', () => {
  test.afterEach(async ({ page }) => {
    await deleteSeededRecords(page)
  })

  test('the Owner role follows every permission and cannot be deleted', async ({ page }) => {
    const session = await login(page)
    await page.goto(ROLES_PATH(session.store_id))

    const ownerRow = page
      .getByRole('row')
      .filter({ hasText: /^owner/i })
      .first()
    await expect(ownerRow.getByText(/all permissions/i)).toBeVisible({ timeout: 15_000 })

    await ownerRow.getByRole('button').last().click()
    await expect(page.getByRole('menuitem', { name: /edit/i })).toBeVisible()
    await expect(page.getByRole('menuitem', { name: /delete/i })).toHaveCount(0)
    await page.keyboard.press('Escape')

    await ownerRow.click()
    await expect(
      page.getByRole('switch', { name: /all permissions, including ones added later/i }),
    ).toBeChecked()
  })

  test('adds a seller role and invites with it from a seller page', async ({ page }) => {
    const session = await login(page)
    const name = unique('E2E Packer')

    await page.goto(ROLES_PATH(session.store_id))
    await page.getByRole('button', { name: /add role/i }).click()
    await page.locator('#role-name').fill(name)
    await page.getByRole('button', { name: /^read only$/i }).click()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('row').filter({ hasText: name })).toBeVisible({ timeout: 15_000 })
    const role = (
      await adminRequest<{ data: { id: string; name: string }[] }>(
        page,
        session,
        'get',
        '/seller_roles',
      )
    ).data.find((candidate) => candidate.name === name)

    try {
      // An approved seller is past the lifecycle invite, so the team card's is the only one.
      await page.goto(`/${session.store_id}/sellers`)
      await page
        .getByRole('link', { name: new RegExp(`^${escapeRegex(FIXTURE_LEDGER_SELLER)}$`) })
        .click()
      await expect(page.getByRole('heading', { name: FIXTURE_LEDGER_SELLER })).toBeVisible()
      const seller = { id: new URL(page.url()).pathname.split('/').pop() }
      await page.getByRole('button', { name: /^invite$/i }).click()
      const email = `e2e-packer-${Date.now()}@example.com`
      await page.locator('#invite-email').fill(email)
      await page.locator('#invite-role').click()
      await page.getByRole('option', { name }).click()
      await page.getByRole('button', { name: /send invitation/i }).click()

      const pendingRow = page.getByRole('row').filter({ hasText: email })
      await expect(pendingRow.getByText(name)).toBeVisible({ timeout: 15_000 })

      // Deleting the role is refused while an invitation to it can be accepted.
      const { data } = await adminRequest<{ data: { id: string; email: string }[] }>(
        page,
        session,
        'get',
        `/sellers/${seller.id}/invitations`,
      )
      for (const invitation of data.filter((candidate) => candidate.email === email)) {
        await adminRequest(
          page,
          session,
          'delete',
          `/sellers/${seller.id}/invitations/${invitation.id}`,
        )
      }
    } finally {
      if (role) await adminRequest(page, session, 'delete', `/seller_roles/${role.id}`)
    }
  })

  test("changes a member's role on the seller page", async ({ page }) => {
    const session = await login(page)
    // Seeded before the seller, so it is deleted after the seller dissolves its team.
    const role = await seedRecord<{ id: string; name: string }>(page, session, '/seller_roles', {
      name: unique('E2E Shipping'),
      permissions: ['read_orders'],
    })
    const { seller, email } = await sellerWithMember(page, session)

    await page.goto(`/${session.store_id}/sellers/${seller.id}`)
    const memberRow = page.getByRole('row').filter({ hasText: email })
    const picker = memberRow.getByRole('combobox')
    await expect(picker).toHaveText(/owner/i, { timeout: 15_000 })

    const option = page.getByRole('option', { name: new RegExp(`^${escapeRegex(role.name)}$`) })

    // Only an owner can invite, so the last one keeps the role.
    await picker.click()
    await option.click()
    await expect(page.getByText(/at least one owner/i)).toBeVisible()
    await expect(picker).toHaveText(/owner/i)

    await addOwner(page, session, seller.id)
    await page.reload()
    await expect(picker).toHaveText(/owner/i, { timeout: 15_000 })
    await picker.click()
    await option.click()
    await expect(page.getByText(/role changed/i)).toBeVisible()
    await expect(picker).toHaveText(role.name)

    // A store role's id is not one of this seller's roles, so it answers 404
    // rather than making the member a store admin.
    const { data: members } = await adminRequest<{ data: { id: string; email: string }[] }>(
      page,
      session,
      'get',
      `/sellers/${seller.id}/team`,
    )
    const member = members.find((candidate) => candidate.email === email)
    const { data: storeRoles } = await adminRequest<{ data: { id: string }[] }>(
      page,
      session,
      'get',
      '/roles',
    )
    const refused = await page.request.patch(
      `/api/v3/admin/sellers/${seller.id}/team/${member?.id}`,
      {
        headers: {
          Authorization: `Bearer ${session.accessToken}`,
          'X-Spree-Store-Id': session.store_id,
        },
        data: { role_ids: [storeRoles[0].id] },
      },
    )
    expect(refused.status()).toBe(404)
  })
})
