import { expect, test } from '@playwright/test'
import { login } from './helpers'

// A deploy replaces the hashed chunks, so a tab opened before it asks for a
// lazy chunk the server no longer has. The developer inspector drawer is
// such a chunk: loaded the first time it opens. Answering its request with a
// 404 stands in for the deploy.
const DRAWER_CHUNK = /developer-inspector-drawer[-.][^/]*$/

test.describe('stale build recovery', () => {
  test('reloads once into the new build, and shows the error when the chunk is still missing', async ({
    page,
  }) => {
    const session = await login(page)
    const userMenu = page.getByRole('button', { name: /user menu/i })
    await expect(userMenu).toBeVisible()

    await page.route(DRAWER_CHUNK, (route) => route.fulfill({ status: 404, body: '' }))
    let loads = 0
    page.on('load', () => {
      loads += 1
    })

    // The chunk fails: the page reloads instead of showing a dead error.
    await page.keyboard.press('ControlOrMeta+Shift+KeyD')
    await expect.poll(() => loads).toBe(1)
    await expect(page).toHaveURL(new RegExp(`/${session.store_id}`))
    await expect(userMenu).toBeVisible()

    // Still missing moments later, so this is not a stale tab: no second
    // reload (no loop). The error shows, and "Try again" offers a reload.
    await page.keyboard.press('ControlOrMeta+Shift+KeyD')
    await expect(
      page.getByText(/dynamically imported module|importing a module script failed/i),
    ).toBeVisible()
    await expect(page.getByRole('button', { name: /try again/i })).toBeVisible()
    expect(loads).toBe(1)
  })
})
