import { expect, type Page, test } from '@playwright/test'
import { login } from './helpers'

// The test app runs without spree_emails, which registers the editable
// templates, so the spec answers the template endpoints itself.
async function stubTemplate(page: Page, id: string) {
  const body =
    '<mj-section><mj-column><mj-text>{{ order.number }}</mj-text></mj-column></mj-section>'
  await page.route('**/api/v3/admin/email_templates/**', (route) => {
    const path = new URL(route.request().url()).pathname
    if (path.endsWith('/revisions') || path.endsWith('/sample_records')) {
      return route.fulfill({
        json: {
          data: [],
          meta: {
            page: 1,
            limit: 25,
            count: 0,
            pages: 1,
            from: 0,
            to: 0,
            in: 0,
            previous: null,
            next: null,
          },
        },
      })
    }
    if (path.endsWith('/preview')) {
      return route.fulfill({
        json: {
          id,
          subject: 'Order confirmation',
          html: '<p>R100</p>',
          text: 'R100',
          email_key: id,
          variables: {},
        },
      })
    }
    return route.fulfill({
      json: {
        id,
        key: id.replaceAll('.', '/'),
        subject: 'Order confirmation',
        body,
        language: 'en',
        customized_languages: [],
        kind: 'email',
        customized: false,
        published_at: null,
        default_subject: 'Order confirmation',
        default_body: body,
        published_language: null,
        default_changed: false,
        base_subject: null,
        base_body: null,
        draft: null,
      },
    })
  })
}

test.describe('email template variables', () => {
  for (const [id, variable] of [
    ['spree.order_mailer.confirm_email', 'order'],
    ['spree.order_group_mailer.confirm_email', 'order_group'],
  ] as const) {
    test(`offers the custom fields shoppers filled in on ${id}`, async ({ page }) => {
      const creds = await login(page)
      await stubTemplate(page, id)

      await page.goto(`/${creds.store_id}/settings/emails/templates/${id}`)

      await expect(
        page.getByRole('button', { name: `Insert ${variable}.custom_fields` }),
      ).toBeVisible({ timeout: 15_000 })
    })
  }
})
