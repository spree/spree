import { expect, test } from '@playwright/test'
import { addTeammate, adminRequest, login, TEAMMATE_PASSWORD } from './helpers'

// A catalog's audience is companies and customer groups, which are customer
// records: a teammate who manages products but not customers does not see it,
// and saving the catalog leaves it as it was.
test.describe('catalog audience permissions', () => {
  test('hides the audience from staff without the customers permission and keeps it on save', async ({
    page,
  }) => {
    const session = await login(page)
    const stamp = Date.now()
    const email = `e2e-merchandiser-${stamp}@example.com`

    const company = await adminRequest<{ id: string }>(page, session, 'post', '/companies', {
      name: `E2E Audience ${stamp}`,
    })
    const catalog = await adminRequest<{ id: string }>(page, session, 'post', '/catalogs', {
      name: `E2E Audience Catalog ${stamp}`,
    })
    await adminRequest(page, session, 'post', `/catalogs/${catalog.id}/assign`, {
      assignable_type: 'company',
      assignable_id: company.id,
    })

    const role = await adminRequest<{ id: string }>(page, session, 'post', '/roles', {
      name: `e2e-merchandiser-${stamp}`,
      permissions: ['read_products', 'write_products'],
    })
    await addTeammate(page, session, email, role.id)

    const audience = page.getByText('Audiences', { exact: true })

    // The admin sees the catalog's audience.
    await page.goto(`/${session.store_id}/products/catalogs/${catalog.id}`)
    await expect(audience).toBeVisible({ timeout: 15_000 })

    // The teammate edits the catalog without seeing its audience.
    await login(page, { email, password: TEAMMATE_PASSWORD })
    await page.goto(`/${session.store_id}/products/catalogs/${catalog.id}`)
    const name = page.locator('#catalog-name')
    await expect(name).toBeVisible({ timeout: 15_000 })
    await expect(audience).toHaveCount(0)

    const renamed = `E2E Renamed Catalog ${stamp}`
    await name.fill(renamed)
    await page
      .getByRole('main')
      .getByRole('button', { name: /^save$/i })
      .first()
      .click()
    await expect(page.getByRole('heading', { name: renamed })).toBeVisible({ timeout: 15_000 })

    // The audience is still there.
    const saved = await adminRequest<{ assignments: { assignable_id: string }[] }>(
      page,
      session,
      'get',
      `/catalogs/${catalog.id}?expand=assignments`,
    )
    expect(saved.assignments.map((assignment) => assignment.assignable_id)).toEqual([company.id])

    // A new catalog skips the audience step for the teammate.
    await page.goto(`/${session.store_id}/products/catalogs`)
    await page.getByRole('button', { name: /add catalog/i }).click()
    const wizard = page.getByRole('dialog')
    await expect(wizard.getByRole('button', { name: /^details$/i })).toHaveAttribute(
      'aria-current',
      'step',
    )
    await expect(wizard.getByRole('button', { name: /^products$/i })).toBeVisible()
    await expect(wizard.getByRole('button', { name: /^audience$/i })).toHaveCount(0)
  })
})
