import type { PaymentMethod } from '@spree/admin-sdk'
import { Avatar, AvatarFallback, AvatarImage, cn } from '@spree/dashboard-ui'

/** A payment method's provider logo, or the first letter of its name when it has none. */
export function PaymentMethodLogo({
  method,
  className,
}: {
  method: Pick<PaymentMethod, 'name' | 'logo_url'>
  className?: string
}) {
  return (
    <Avatar
      className={cn(
        'size-8 rounded-md p-1 after:rounded-md after:border-border-subtle',
        method.logo_url ? 'bg-white' : 'bg-background',
        className,
      )}
    >
      {method.logo_url && (
        <AvatarImage src={method.logo_url} alt="" className="rounded-none object-contain" />
      )}
      <AvatarFallback className="rounded-md bg-transparent font-semibold text-xs">
        {method.name.charAt(0).toUpperCase()}
      </AvatarFallback>
    </Avatar>
  )
}
