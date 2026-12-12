import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { EmailLink } from './email-link'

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

  it('shows a dash when there is no address', () => {
    expect(renderToStaticMarkup(<EmailLink email={null} />)).toBe('<span>—</span>')
  })
})
