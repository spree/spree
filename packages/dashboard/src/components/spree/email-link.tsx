import { cn } from '@spree/dashboard-ui'
import { erasedFieldValue } from '../../lib/erased-customer'

/**
 * An email address the merchant can click to write to, rather than copy into
 * their mail client. An erased customer's address is a placeholder at an
 * unroutable domain, so it is shown as absent and never linked.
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
  const value = erasedFieldValue(email, anonymized)
  const address = email?.trim()
  if (anonymized || !address) return <span className={className}>{value}</span>

  return (
    <a href={`mailto:${address}`} className={cn('link', className)}>
      {address}
    </a>
  )
}
