import { cn } from '@spree/dashboard-ui'
import { erasedFieldValue, isErasedEmail } from '../../lib/erased-customer'

/**
 * A `mailto:` URL that addresses exactly this one recipient.
 *
 * Email validation accepts `?`, `&`, `=` and `%` in the local part, as RFC 5322
 * allows, so an address used raw could end the recipient early and add headers
 * of its own: `x?bcc=someone%40example.com@shop.com` would open a draft with a
 * hidden BCC. Percent-encoding the address (RFC 6068) keeps every character in
 * the recipient. Only the `@` separator is left as is so mail clients show the
 * address as typed.
 */
export function mailtoHref(address: string): string {
  return `mailto:${encodeURIComponent(address).replace(/%40/gi, '@')}`
}

/**
 * An email address the merchant can click to write to, rather than copy into
 * their mail client. An erased customer's address is a placeholder at an
 * unroutable domain, so it is shown as absent and never linked — whether the
 * record says it was erased or, as on a guest order, only the address does.
 */
export function EmailLink({
  email,
  anonymized,
  className,
}: {
  email: string | null | undefined
  anonymized?: boolean | null
  className?: string
}) {
  const erased = anonymized || isErasedEmail(email)
  const value = erasedFieldValue(email, erased)
  const address = email?.trim()
  if (erased || !address) return <span className={className}>{value}</span>

  return (
    <a href={mailtoHref(address)} className={cn('link', className)}>
      {address}
    </a>
  )
}
