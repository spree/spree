import type { ComponentProps, ReactNode } from 'react'
import { cn } from '../lib/utils'
import { Avatar, AvatarFallback, AvatarImage } from '../ui/avatar'
import { Item, ItemActions, ItemContent, ItemDescription, ItemMedia, ItemTitle } from '../ui/item'

/** An outside service's logo, a hosted URL or a data URI, or the first letter of its name without one. */
export function IntegrationLogo({ name, logoUrl }: { name: string; logoUrl: string | null }) {
  return (
    // Brand logos are drawn for a light background, so the tile behind one
    // stays white in dark mode too; the letter fallback follows the theme.
    // The tile is 16:9 because most logos are wordmarks, and every tile shares
    // the shape so names line up. A logo fills it, clipped to its corners so
    // it never spills past the border drawn over it.
    <Avatar
      className={cn(
        'aspect-video h-10 w-auto shrink-0 rounded-lg after:rounded-lg after:border-border-subtle',
        logoUrl ? 'overflow-hidden bg-white' : 'bg-background p-1.5',
      )}
    >
      {logoUrl && <AvatarImage src={logoUrl} className="aspect-auto rounded-lg object-contain" />}
      <AvatarFallback className="rounded-md bg-transparent font-semibold">
        {name.charAt(0).toUpperCase()}
      </AvatarFallback>
    </Avatar>
  )
}

export type ProviderRowStatus = 'active' | 'inactive' | 'not_connected'

/**
 * One line of a settings page that lists outside services: a logo, a name
 * with its state, and what can be done with it. Goes inside a list in a card.
 */
export function ProviderRow({
  name,
  logoUrl,
  status,
  statusLabel,
  description,
  badges,
  details,
  actions,
  ...props
}: {
  name: string
  logoUrl: string | null
  status: ProviderRowStatus
  statusLabel: string
  description?: string | null
  badges?: ReactNode
  /** Shown under the description, such as a payment method's conditions. */
  details?: ReactNode
  actions?: ReactNode
} & Omit<ComponentProps<'li'>, 'children'>) {
  return (
    <li {...props}>
      <Item className="flex-nowrap gap-3 rounded-none border-0 px-3.5 py-3">
        <ItemMedia>
          <IntegrationLogo name={name} logoUrl={logoUrl} />
        </ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle className="flex-wrap">
            {name}
            <span className="flex items-center gap-1.5 font-normal text-muted-foreground text-xs">
              <span
                aria-hidden
                className={cn(
                  'size-1.5 shrink-0 rounded-full',
                  status === 'active' && 'bg-success',
                  status === 'inactive' && 'bg-warning',
                  status === 'not_connected' && 'bg-muted-foreground/40',
                )}
              />
              {statusLabel}
            </span>
            {badges}
          </ItemTitle>
          {description && <ItemDescription className="line-clamp-1">{description}</ItemDescription>}
          {details}
        </ItemContent>
        <ItemActions className="shrink-0 gap-3">{actions}</ItemActions>
      </Item>
    </li>
  )
}
