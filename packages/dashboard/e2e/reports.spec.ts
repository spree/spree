import { expect, test } from '@playwright/test'
import { login } from './helpers'

const REPORTS_PATH = (storeId: string) => `/${storeId}/reports`

test.describe('reports', () => {
  test('lists the built-in reports and opens one', async ({ page }) => {
    const creds = await login(page)
    await page.goto(REPORTS_PATH(creds.store_id))

    // A row link's accessible name is the report name followed by its
    // description, so anchor the start only — and anchor it, or this also
    // matches "Net sales over time".
    await expect(page.getByRole('link', { name: /^sales over time\b/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByText(/^built-in$/i).first()).toBeVisible()

    await page.getByRole('link', { name: /^sales over time\b/i }).click()

    await expect(page.getByRole('heading', { name: /^sales over time$/i })).toBeVisible({
      timeout: 15_000,
    })
    // A time-series report renders the metric tiles and the comparison legend.
    await expect(page.getByRole('button', { name: /total sales/i })).toBeVisible()
    await expect(page.getByText(/^previous period$/i)).toBeVisible()
    // Built-in reports offer a copy, never an in-place save.
    await expect(page.getByRole('button', { name: /save a copy/i })).toBeVisible()
    await expect(page.getByRole('button', { name: /^save$/i })).toHaveCount(0)
  })

  test('builds, saves, renames and deletes a custom report', async ({ page }) => {
    const creds = await login(page)
    const name = `Orders by payment ${Date.now()}`
    await page.goto(`${REPORTS_PATH(creds.store_id)}/new`)

    await expect(page.getByRole('heading', { name: /^new report$/i })).toBeVisible({
      timeout: 15_000,
    })

    // Group the default metrics by payment status → a ranked table.
    await page.getByRole('combobox', { name: /group by/i }).click()
    await page.getByRole('option', { name: /payment status/i }).click()
    // The seeded database may hold no completed orders in range — a ranked
    // table with the breakdown column, or the empty state, both prove the
    // query ran with the new shape.
    await expect(
      page
        .getByRole('columnheader', { name: /payment status/i })
        .or(page.getByText(/no data for this period/i)),
    ).toBeVisible({ timeout: 15_000 })

    // A filter opens on its values as soon as it is added, and shows the pick.
    await page.getByRole('button', { name: /add filter/i }).click()
    await page.getByRole('menuitem', { name: /^sales channel$/i }).click()
    await page.getByPlaceholder(/search sales channel/i).click()
    await page.getByRole('option').first().click()
    await page.keyboard.press('Escape')
    await expect(page.getByRole('button', { name: /^sales channel\s*1$/i })).toBeVisible()
    await page.getByRole('button', { name: /remove filter: sales channel/i }).click()
    await expect(page.getByRole('button', { name: /^sales channel/i })).toHaveCount(0)

    await page.getByRole('button', { name: /^save$/i }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByLabel(/^name$/i).fill(name)
    await dialog.getByRole('button', { name: /^save$/i }).click()

    await expect(page.getByRole('heading', { name })).toBeVisible({ timeout: 15_000 })
    await expect(page.getByRole('button', { name: /export csv/i })).toBeVisible()

    // Rename through the more-actions menu.
    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /rename/i }).click()
    await page
      .getByRole('dialog')
      .getByLabel(/^name$/i)
      .fill(`${name} renamed`)
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^save$/i })
      .click()
    await expect(page.getByRole('heading', { name: `${name} renamed` })).toBeVisible({
      timeout: 15_000,
    })

    // Delete from the same menu and land back on the list.
    await page.getByRole('button', { name: /more actions/i }).click()
    await page.getByRole('menuitem', { name: /^delete$/i }).click()
    await page
      .getByRole('dialog')
      .getByRole('button', { name: /^delete$/i })
      .click()
    await expect(page.getByRole('link', { name: /^sales over time\b/i })).toBeVisible({
      timeout: 15_000,
    })
    await expect(page.getByRole('link', { name: `${name} renamed` })).toHaveCount(0)
  })

  test('lists a group with no value as an unnamed row', async ({ page }) => {
    const creds = await login(page)
    // Discounts applied without a code group under a null `coupon_code`. The
    // seeded store has none, so the report's answer is given one such group.
    await page.route('**/api/v3/admin/reporting/query', async (route) => {
      const response = await route.fetch().catch(() => null)
      // The page cancels a query it no longer needs, which disposes its response.
      const result = await response?.json().catch(() => null)
      if (!response || !result) return route.abort().catch(() => {})
      if (result.meta?.dimensions?.[0]?.name !== 'coupon_code') return route.fulfill({ response })
      result.rows = [{ dimensions: { coupon_code: null }, metrics: result.totals }]
      await route.fulfill({ response, json: result })
    })

    await page.goto(`${REPORTS_PATH(creds.store_id)}/new`)
    await expect(page.getByRole('heading', { name: /^new report$/i })).toBeVisible({
      timeout: 15_000,
    })

    // Codes belong to line items, so the order-level defaults make way first.
    await page.getByRole('button', { name: /^metrics/i }).click()
    await page.getByRole('checkbox', { name: /^promotion discounts$/i }).check()
    await page.getByRole('checkbox', { name: /^total sales$/i }).uncheck()
    await page.getByRole('checkbox', { name: /^orders$/i }).uncheck()
    await page.keyboard.press('Escape')
    await page.getByRole('combobox', { name: /group by/i }).click()
    await page.getByRole('option', { name: /^coupon code$/i }).click()

    const table = page.getByTestId('report-table')
    await expect(table.getByRole('columnheader', { name: /^coupon code$/i })).toBeVisible({
      timeout: 15_000,
    })
    // The header, the group with no code, and the total.
    await expect(table.getByRole('row')).toHaveCount(3)
    const group = table.getByRole('row').nth(1)
    await expect(group.getByRole('cell').first()).toHaveText('1.')
    await expect(group).not.toContainText(/null|undefined|unassigned/i)
  })

  test('switches the report to another metric group', async ({ page }) => {
    const creds = await login(page)
    await page.goto(`${REPORTS_PATH(creds.store_id)}/new`)

    await expect(page.getByRole('heading', { name: /^new report$/i })).toBeVisible({
      timeout: 15_000,
    })

    // A new report opens on sales, so a payments metric belongs to another
    // group — it must still be pickable, and picking it switches the report.
    await page.getByRole('button', { name: /^metrics/i }).click()
    const payments = page.getByRole('checkbox', { name: /^payments received$/i })
    await expect(payments).toBeEnabled()
    await payments.check()

    await expect(payments).toBeChecked()
    await expect(page.getByRole('checkbox', { name: /^total sales$/i })).not.toBeChecked()
    await page.keyboard.press('Escape')
    // The breakdown followed the switch onto the payments clock, so the
    // report still charts a series rather than dropping to bare totals.
    await expect(page.getByRole('combobox', { name: /group by/i })).toHaveText(/payment date/i)
    await expect(page.getByText(/pick at least one metric/i)).toHaveCount(0)
  })

  test('pins the table header below the page header, aligned with its columns', async ({
    page,
  }) => {
    // Narrow enough that the report's columns do not fit its card.
    await page.setViewportSize({ width: 1024, height: 800 })
    const creds = await login(page)
    await page.goto(REPORTS_PATH(creds.store_id))
    await page.getByRole('link', { name: /^net sales over time\b/i }).click()

    const table = page.getByTestId('report-table')
    const rows = table.locator('tbody tr')
    await expect(rows.nth(20)).toBeVisible({ timeout: 15_000 })
    await rows.last().scrollIntoViewIfNeeded()

    const pageHeader = page
      .locator('header')
      .filter({ has: page.getByRole('heading', { level: 1, name: /^net sales over time$/i }) })
    const pinnedHeader = page.locator('[data-pinned-header] thead tr')
    // The column row pins flush under the page's own sticky header instead
    // of sliding underneath it.
    await expect(async () => {
      const header = await pageHeader.boundingBox()
      const row = await pinnedHeader.boundingBox()
      expect(header && row).toBeTruthy()
      expect(Math.abs(row!.y - (header!.y + header!.height))).toBeLessThanOrEqual(1)
    }).toPass()
    // Pinned, the row drops the card's rounded corners.
    await expect(pinnedHeader.locator('th').first()).toHaveCSS('border-top-left-radius', '0px')

    // Every column label sits over its own column, and the dates stay on one
    // line: the table scrolls sideways rather than squeezing them.
    const headerCells = pinnedHeader.locator('th')
    const dataCells = rows.last().locator('td')
    await expect(headerCells).toHaveCount(await dataCells.count())
    for (let i = 0; i < (await dataCells.count()); i++) {
      const head = await headerCells.nth(i).boundingBox()
      const cell = await dataCells.nth(i).boundingBox()
      expect(Math.abs(head!.x - cell!.x)).toBeLessThanOrEqual(1)
      expect(Math.abs(head!.width - cell!.width)).toBeLessThanOrEqual(1)
    }
    const dateCell = await rows.first().locator('td').first().boundingBox()
    const totalCell = await rows.last().locator('td').first().boundingBox()
    expect(Math.abs(dateCell!.height - totalCell!.height)).toBeLessThanOrEqual(1)
  })
})
