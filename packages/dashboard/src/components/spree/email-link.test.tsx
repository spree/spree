import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { EmailLink, mailtoHref } from './email-link'

describe('EmailLink', () => {
  it('links the address so the merchant can write to it', () => {
    const html = renderToStaticMarkup(<EmailLink email=" jane@example.com " />)

    expect(html).toContain('href="mailto:jane@example.com"')
    expect(html).toContain('>jane@example.com</a>')
  })

  it('does not link an erased customer’s placeholder address', () => {
    const html = renderToStaticMarkup(<EmailLink email="x1@erased.invalid" anonymized />)

    expect(html).not.toContain('<a')
    expect(html).not.toContain('erased.invalid')
    expect(html).toContain('—')
  })

  it('does not link an erased guest order’s placeholder, which carries no flag', () => {
    const html = renderToStaticMarkup(
      <EmailLink email="anonymized-0b8e2c1a-1f7d-4c8e-9a51-3d2f6e7b9c40@example.invalid" />,
    )

    expect(html).toBe('<span>—</span>')
  })

  it('keeps query characters in the address from adding headers to the draft', () => {
    const href = mailtoHref('x?bcc=someone%40example.com&cc=a@shop.com')

    expect(href).toBe('mailto:x%3Fbcc%3Dsomeone%2540example.com%26cc%3Da@shop.com')
    expect(new URL(href).search).toBe('')
  })

  it('shows a dash when there is no address', () => {
    expect(renderToStaticMarkup(<EmailLink email={null} />)).toBe('<span>—</span>')
  })
})
