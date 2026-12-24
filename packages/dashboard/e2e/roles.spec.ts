import { expect, type Page, test } from '@playwright/test'
import { addTeammate, adminRequest, escapeRegex, login, TEAMMATE_PASSWORD } from './helpers'

const ROLES_PATH = (storeId: string) => `/${storeId}/settings/roles`

async function gotoRoles(page: Page, storeId: string) {
  await page.goto(ROLES_PATH(storeId))
  await expect(page.getByRole('button', { name: /add role/i })).toBeVisible({ timeout: 15_000 })
}

function sheet(page: Page) {
  return page.getByRole('dialog')
}

test.describe('roles', () => {
  test('lists roles with the protected admin role', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    await expect(page.getByRole('cell', { name: /admin/i }).first()).toBeVisible()
    await expect(page.getByText(/full access/i).first()).toBeVisible()
  })

  test('creates a role from the permission grid and edits it', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    const name = `e2e-support-${Date.now()}`

    await page.getByRole('button', { name: /add role/i }).click()
    await expect(sheet(page)).toBeVisible()

    await page.locator('#role-name').fill(name)
    await page.locator('#role-description').fill('Read-only support role')
    await sheet(page)
      .getByRole('checkbox', { name: /view orders/i })
      .check()
    await sheet(page)
      .getByRole('checkbox', { name: /view customers/i })
      .check()
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()

    // Sheet closes; the new role and its human-readable badges show in the list.
    await expect(sheet(page)).toHaveCount(0, { timeout: 15_000 })
    await expect(page.getByRole('cell', { name: new RegExp(name, 'i') })).toBeVisible()
    await expect(page.getByText('View Orders').first()).toBeVisible()

    // Round-trip: reopen the row, grant manage on orders, save.
    await page.getByRole('cell', { name: new RegExp(name, 'i') }).click()
    await expect(sheet(page).locator('#role-name')).toHaveValue(name, { timeout: 15_000 })

    await sheet(page)
      .getByRole('checkbox', { name: /manage orders/i })
      .check()
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()

    await expect(page.getByText(/role updated/i)).toBeVisible({ timeout: 15_000 })
    await expect(sheet(page)).toHaveCount(0)
  })

  test('grants subscription permissions and keeps them after reopening', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    const name = `e2e-subscriptions-${Date.now()}`
    await page.getByRole('button', { name: /add role/i }).click()
    await page.locator('#role-name').fill(name)
    await sheet(page)
      .getByRole('checkbox', { name: /view subscriptions/i })
      .check()
    await sheet(page)
      .getByRole('checkbox', { name: /manage subscriptions/i })
      .check()
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(sheet(page)).toHaveCount(0, { timeout: 15_000 })

    await page.getByRole('cell', { name: new RegExp(escapeRegex(name), 'i') }).click()
    await expect(sheet(page).locator('#role-name')).toHaveValue(name, { timeout: 15_000 })
    await expect(sheet(page).getByRole('checkbox', { name: /view subscriptions/i })).toBeChecked()
    await expect(sheet(page).getByRole('checkbox', { name: /manage subscriptions/i })).toBeChecked()
  })

  test('starts from a template', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    await page.getByRole('button', { name: /add role/i }).click()
    await sheet(page)
      .getByRole('button', { name: /^support$/i })
      .click()

    // The template pre-fills the grid; "view orders" is part of Support.
    await expect(sheet(page).getByRole('checkbox', { name: /view orders/i })).toBeChecked()

    const name = `e2e-template-${Date.now()}`
    await page.locator('#role-name').fill(name)
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()

    await expect(page.getByRole('cell', { name: new RegExp(name, 'i') })).toBeVisible({
      timeout: 15_000,
    })
  })

  // The row opens the editor on click, so the overflow trigger has to swallow
  // its own click — otherwise reaching for what is hidden opens the sheet
  // instead. The tooltip's own appearance is left to the design system; what
  // matters here is that asking for it is not a click on the row.
  test('the overflow count does not open the editor', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    const name = `e2e-overflow-${Date.now()}`
    await page.getByRole('button', { name: /add role/i }).click()
    await sheet(page)
      .getByRole('button', { name: /^order manager$/i })
      .click()
    await page.locator('#role-name').fill(name)
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(sheet(page)).toHaveCount(0, { timeout: 15_000 })

    // Order manager grants more than the row previews, so the count shows.
    const row = page.getByRole('row').filter({ hasText: new RegExp(name, 'i') })
    const more = row.getByRole('button', { name: /\+\d+ more/i })
    await expect(more).toBeVisible()

    await more.click()
    await expect(sheet(page)).toHaveCount(0)

    // Still on the list, with the row intact.
    await expect(more).toBeVisible()
  })

  test('the admin role opens read-only', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    await page
      .getByRole('cell', { name: /^admin/i })
      .first()
      .click()
    await expect(
      sheet(page)
        .getByText(/protected/i)
        .first(),
    ).toBeVisible({ timeout: 15_000 })
    await expect(sheet(page).getByRole('button', { name: /^save$/i })).toHaveCount(0)
    await expect(sheet(page).locator('#role-name')).toBeDisabled()
  })

  test('duplicates a role', async ({ page }) => {
    const creds = await login(page)
    await gotoRoles(page, creds.store_id)

    const name = `e2e-dup-src-${Date.now()}`
    await page.getByRole('button', { name: /add role/i }).click()
    await page.locator('#role-name').fill(name)
    await sheet(page)
      .getByRole('checkbox', { name: /view orders/i })
      .check()
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(page.getByRole('cell', { name: new RegExp(name, 'i') })).toBeVisible({
      timeout: 15_000,
    })

    await page
      .getByRole('row', { name: new RegExp(name, 'i') })
      .getByRole('button')
      .last()
      .click()
    await page.getByRole('menuitem', { name: /duplicate/i }).click()

    // The copy carries the source's permissions and a distinct name.
    await expect(sheet(page).getByRole('checkbox', { name: /view orders/i })).toBeChecked({
      timeout: 15_000,
    })
    await expect(sheet(page).locator('#role-name')).toHaveValue(new RegExp(name, 'i'))
  })

  // Emptying a role takes its keys away from everyone who holds it, so a
  // teammate who manages staff may only remove the keys they hold themselves.
  // Clear moves those and leaves the rest of the role as it was.
  test('clear keeps the keys a teammate cannot grant', async ({ page, browser }) => {
    const session = await login(page)
    const stamp = Date.now()
    const financeName = `e2e-finance-${stamp}`
    const email = `e2e-staff-manager-${stamp}@example.com`

    await adminRequest(page, session, 'post', '/roles', {
      name: financeName,
      permissions: ['write_payments', 'write_refunds', 'read_orders'],
    })
    const staffManager = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-staff-manager-${stamp}`,
      permissions: ['write_staff', 'read_orders'],
    })
    await addTeammate(page, session, email, staffManager.id)

    const context = await browser.newContext({ baseURL: new URL(page.url()).origin })
    try {
      const teammate = await context.newPage()
      await login(teammate, { email, password: TEAMMATE_PASSWORD })
      await gotoRoles(teammate, session.store_id)

      const financeRow = new RegExp(escapeRegex(financeName), 'i')
      await teammate.getByRole('cell', { name: financeRow }).click()
      await expect(sheet(teammate).locator('#role-name')).toHaveValue(financeName, {
        timeout: 15_000,
      })

      await sheet(teammate)
        .getByRole('button', { name: /^clear$/i })
        .click()
      await expect(
        sheet(teammate).getByRole('checkbox', { name: /^view orders$/i }),
      ).not.toBeChecked()
      await expect(
        sheet(teammate).getByRole('checkbox', { name: /^manage payments$/i }),
      ).toBeChecked()
      await expect(
        sheet(teammate).getByRole('checkbox', { name: /^manage refunds$/i }),
      ).toBeChecked()

      await sheet(teammate)
        .getByRole('button', { name: /^save$/i })
        .click()
      await expect(teammate.getByText(/role updated/i)).toBeVisible({ timeout: 15_000 })

      await teammate.getByRole('cell', { name: financeRow }).click()
      await expect(sheet(teammate).locator('#role-name')).toHaveValue(financeName, {
        timeout: 15_000,
      })
      await expect(
        sheet(teammate).getByRole('checkbox', { name: /^manage payments$/i }),
      ).toBeChecked()
      await expect(
        sheet(teammate).getByRole('checkbox', { name: /^view orders$/i }),
      ).not.toBeChecked()
    } finally {
      await context.close()
    }
  })

  test('blocks deleting a role while staff hold it, allows after unassign', async ({ page }) => {
    const creds = await login(page)
    const name = `e2e-held-${Date.now()}`
    // Escaped so a name with regex characters matches literally.
    const roleName = new RegExp(escapeRegex(name), 'i')

    // Create the role.
    await gotoRoles(page, creds.store_id)
    await page.getByRole('button', { name: /add role/i }).click()
    await page.locator('#role-name').fill(name)
    await sheet(page)
      .getByRole('checkbox', { name: /view orders/i })
      .check()
    await sheet(page)
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(page.getByRole('cell', { name: roleName })).toBeVisible({
      timeout: 15_000,
    })

    // Assign it to the signed-in admin from the staff page. The email comes
    // from the fixtures rather than a literal — seeds no longer mint a
    // well-known admin, so global-setup creates one and reports its address.
    const adminRow = new RegExp(escapeRegex(creds.admin_email), 'i')
    await page.goto(`/${creds.store_id}/settings/staff`)
    await page.getByRole('row', { name: adminRow }).getByRole('button').last().click()
    await page.getByRole('menuitem', { name: /edit/i }).click()
    await page.getByRole('checkbox', { name: roleName }).check()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByText(roleName).first()).toBeVisible({ timeout: 15_000 })

    // Delete is disabled while the role is held.
    await gotoRoles(page, creds.store_id)
    const row = page.getByRole('row', { name: roleName })
    await row.getByRole('button').last().click()
    await expect(page.getByRole('menuitem', { name: /delete/i })).toBeDisabled()
    await page.keyboard.press('Escape')

    // Unassign, then delete goes through.
    await page.goto(`/${creds.store_id}/settings/staff`)
    await page.getByRole('row', { name: adminRow }).getByRole('button').last().click()
    await page.getByRole('menuitem', { name: /edit/i }).click()
    await page.getByRole('checkbox', { name: roleName }).uncheck()
    await page.getByRole('button', { name: /^save$/i }).click()
    await expect(page.getByRole('row', { name: adminRow }).getByText(roleName)).toHaveCount(0, {
      timeout: 15_000,
    })

    await gotoRoles(page, creds.store_id)
    await row.getByRole('button').last().click()
    await page.getByRole('menuitem', { name: /delete/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(page.getByRole('cell', { name: roleName })).toHaveCount(0, {
      timeout: 15_000,
    })
  })
})
