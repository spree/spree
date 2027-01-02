import { Avatar, AvatarFallback, AvatarImage, cn, tintClasses, tintFor } from '@spree/dashboard-ui'
import type * as React from 'react'
import { getInitials } from '../lib/formatters'

/**
 * A person's picture, or their initials in a colour that stays theirs on every
 * page. Every list, menu and timeline draws people through it.
 */
export function PersonAvatar({
  name,
  email,
  avatarUrl,
  ...props
}: {
  name?: string | null
  email?: string | null
  avatarUrl?: string | null
} & Omit<React.ComponentProps<typeof Avatar>, 'children'>) {
  return (
    <Avatar {...props}>
      {avatarUrl && <AvatarImage src={avatarUrl} alt="" />}
      <AvatarFallback
        // Seeded by the shown name: an activity's actor carries no email.
        className={cn('icon-tile text-xs', tintClasses[tintFor(name?.trim() || email || '')])}
      >
        {getInitials(name, email || '?')}
      </AvatarFallback>
    </Avatar>
  )
}
