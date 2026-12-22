import { Subject, usePermissions } from '@spree/dashboard-core'
import {
  Badge,
  Button,
  CopyToClipboardButton,
  cn,
  Input,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  Label,
  useConfirm,
} from '@spree/dashboard-ui'
import { Loader2Icon, ZapIcon } from '@spree/dashboard-ui/icons'
import { useId } from 'react'
import { useTranslation } from 'react-i18next'
import { useStoreSettings } from '../../hooks/use-store-settings'
import {
  receiving,
  type StorefrontSyncHealth,
  useCheckStorefrontSync,
  useNewStorefrontSyncKey,
  useStorefrontSync,
  useSyncStorefront,
} from '../../hooks/use-storefront-sync'
import { useToggleWebhookEndpoint } from '../../hooks/use-webhook-endpoints'

const KEY = 'admin.pages.settings.storefront.sync'

const BADGES: Record<StorefrontSyncHealth, 'success' | 'warning' | 'destructive' | 'secondary'> = {
  off: 'secondary',
  needs_update: 'warning',
  paused: 'secondary',
  checking: 'secondary',
  unknown: 'secondary',
  working: 'success',
  key_missing: 'destructive',
  key_mismatch: 'destructive',
  unsupported: 'destructive',
  unreachable: 'destructive',
}

/**
 * Storefront sync: whether the storefront clears its cache when the catalog
 * changes, with the one action that moves it forward. Renders nothing
 * without a storefront URL.
 */
export function StorefrontSyncCard({ className }: { className?: string }) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { data: store } = useStoreSettings()
  const sync = useStorefrontSync({ enabled: permissions.can('read', Subject.WebhookEndpoint) })
  const turnOn = useSyncStorefront()
  const check = useCheckStorefrontSync()
  const newKey = useNewStorefrontSyncKey()
  const keyId = useId()
  const confirm = useConfirm()
  const resume = useToggleWebhookEndpoint()

  if (!sync?.health || !store?.storefront_url) return null
  const { health, key } = sync
  const { endpoint } = sync.state
  const storefrontUrl = store.storefront_url

  const canCreate = permissions.can('create', Subject.WebhookEndpoint)
  const canUpdate = permissions.can('update', Subject.WebhookEndpoint)
  const canRenew = canCreate && permissions.can('destroy', Subject.WebhookEndpoint)
  const busy = turnOn.isPending || check.isPending || newKey.isPending || resume.isPending
  const keyProblem = health === 'key_missing' || health === 'key_mismatch'
  // Until the storefront answers with the key, it stays on screen.
  const showKey = !!key && health !== 'working'

  let action: { label: string; run: () => void } | null = null
  if (health === 'off' && canCreate) {
    action = { label: t(`${KEY}.actions.turn_on`), run: () => turnOn.mutate(storefrontUrl) }
  } else if (health === 'needs_update' && canUpdate) {
    action = { label: t(`${KEY}.actions.update`), run: () => turnOn.mutate(storefrontUrl) }
  } else if (health === 'paused' && canUpdate && endpoint) {
    action = {
      label: t(`${KEY}.actions.resume`),
      run: () =>
        resume.mutate(
          { id: endpoint.id, active: true },
          { onSuccess: (resumed) => check.mutate(resumed) },
        ),
    }
  } else if (keyProblem && !key && canRenew && endpoint) {
    action = {
      label: t(`${KEY}.actions.new_key`),
      run: async () => {
        const ok = await confirm({
          title: t(`${KEY}.new_key_confirm.title`),
          message: t(`${KEY}.new_key_confirm.message`),
          variant: 'destructive',
          confirmLabel: t(`${KEY}.actions.new_key`),
        })
        if (ok) newKey.mutate(endpoint)
      },
    }
  } else if (endpoint && receiving(endpoint) && health !== 'checking' && canUpdate) {
    action = { label: t(`${KEY}.actions.check`), run: () => check.mutate(endpoint) }
  }

  return (
    <Item className={cn('rounded-none border-0 px-3.5 py-3', className)}>
      <ItemMedia variant="icon">
        <ZapIcon />
      </ItemMedia>
      <ItemContent>
        <ItemTitle>
          {t(`${KEY}.title`)}
          <Badge variant={BADGES[health]}>
            {health === 'checking' && <Loader2Icon className="animate-spin" />}
            {t(`${KEY}.status.${health}`)}
          </Badge>
        </ItemTitle>
        <ItemDescription className="line-clamp-none">{t(`${KEY}.description`)}</ItemDescription>
        {health !== 'working' && health !== 'checking' && (
          <p
            className={cn(
              'text-base',
              BADGES[health] === 'destructive' ? 'text-destructive' : 'text-muted-foreground',
            )}
            role="status"
          >
            {t(`${KEY}.help.${health}`)}
          </p>
        )}
        {showKey && (
          <div className="flex flex-col gap-2 pt-2">
            <Label htmlFor={keyId}>{t(`${KEY}.key.label`)}</Label>
            <div className="flex items-center gap-1">
              <Input id={keyId} readOnly value={key} spellCheck={false} className="font-mono" />
              <CopyToClipboardButton
                value={key}
                aria-label={t('admin.actions.copy')}
                variant="ghost"
                size="icon"
              />
            </div>
            <p className="text-muted-foreground text-sm">{t(`${KEY}.key.help`)}</p>
          </div>
        )}
      </ItemContent>
      {action && (
        <ItemActions>
          <Button
            type="button"
            size="sm"
            variant={health === 'off' ? 'default' : 'outline'}
            disabled={busy}
            onClick={action.run}
          >
            {busy && <Loader2Icon className="size-4 animate-spin" />}
            {action.label}
          </Button>
        </ItemActions>
      )}
    </Item>
  )
}
