import type { Actor } from '@spree/admin-sdk'
import { Avatar, AvatarFallback, AvatarImage, cn } from '@spree/dashboard-ui'
import { KeyRoundIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { getInitials } from '../lib/formatters'

/**
 * Who performed an action — a member of staff, or the API key an integration
 * called with. A key is marked with an icon so "cancelled by WMS connector"
 * reads as a machine rather than as a colleague with an odd name.
 */
export function ActorLabel({ actor }: { actor?: Actor | null }) {
  const { t } = useTranslation()

  if (!actor) return null

  const label = actor.label ?? t('admin.components.actor_label.unnamed')

  if (actor.type !== 'api_key') return <>{label}</>

  return (
    <span className="inline-flex items-center gap-1.5">
      <KeyRoundIcon className="size-3.5 text-muted-foreground" aria-hidden />
      {label}
      <span className="sr-only">{t('admin.components.actor_label.api_key')}</span>
    </span>
  )
}

/** The picture beside an actor's name: their avatar, their initials, or a key for an API key. */
export function ActorAvatar({
  actor,
  className,
}: {
  actor?: Pick<Actor, 'type' | 'label' | 'avatar_url'> | null
  className?: string
}) {
  return (
    <Avatar className={cn('size-8 rounded-md after:rounded-md', className)}>
      {actor?.avatar_url && <AvatarImage src={actor.avatar_url} alt="" className="rounded-md" />}
      <AvatarFallback className="rounded-md text-xs">
        {actor?.type === 'api_key' ? (
          <KeyRoundIcon className="size-3.5" aria-hidden />
        ) : (
          getInitials(actor?.label, '?')
        )}
      </AvatarFallback>
    </Avatar>
  )
}
