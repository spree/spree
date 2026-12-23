import type { Storefront } from '@spree/admin-sdk'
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
import {
  useCanSyncStorefront,
  useCheckStorefront,
  useRenewStorefrontKey,
  useStorefront,
  useStorefrontKey,
  useUpdateStorefront,
} from '../../hooks/use-storefront'

const KEY = 'admin.pages.settings.storefront.sync'

const BADGES: Record<
  Exclude<Storefront['status'], 'not_connected'>,
  'success' | 'warning' | 'destructive' | 'secondary'
> = {
  sync_off: 'secondary',
  needs_update: 'warning',
  sync_paused: 'secondary',
  checking: 'secondary',
  unknown: 'secondary',
  working: 'success',
  key_missing: 'destructive',
  key_mismatch: 'destructive',
  unsupported: 'destructive',
  unreachable: 'destructive',
}

/** Saving the storefront again turns sync on, updates it or resumes it. */
const TURN_ON_LABELS: Partial<Record<Storefront['status'], 'turn_on' | 'update' | 'resume'>> = {
  sync_off: 'turn_on',
  needs_update: 'update',
  sync_paused: 'resume',
}

/**
 * Storefront sync: whether the storefront clears its cache when the catalog
 * changes, with the one action that moves it forward. Renders nothing
 * without a storefront URL.
 */
export function StorefrontSyncCard({ className }: { className?: string }) {
  const { t } = useTranslation()
  const { data: storefront } = useStorefront()
  const sessionKey = useStorefrontKey(storefront)
  const canSync = useCanSyncStorefront()
  const update = useUpdateStorefront()
  const check = useCheckStorefront()
  const renewKey = useRenewStorefrontKey()
  const keyId = useId()
  const confirm = useConfirm()

  if (!storefront?.storefront_url || storefront.status === 'not_connected') return null
  const { status, storefront_url: storefrontUrl, key_id: currentKeyId } = storefront

  const busy = update.isPending || check.isPending || renewKey.isPending
  // Until the storefront answers with the key, it stays on screen.
  const key = status === 'working' || status === 'sync_off' ? null : sessionKey
  const turnOnLabel = TURN_ON_LABELS[status]

  let action: { label: string; run: () => void } | null = null
  if (turnOnLabel) {
    action = { label: t(`${KEY}.actions.${turnOnLabel}`), run: () => update.mutate(storefrontUrl) }
  } else if ((status === 'key_missing' || status === 'key_mismatch') && !key && currentKeyId) {
    action = {
      label: t(`${KEY}.actions.new_key`),
      run: async () => {
        const ok = await confirm({
          title: t(`${KEY}.new_key_confirm.title`),
          message: t(`${KEY}.new_key_confirm.message`),
          variant: 'destructive',
          confirmLabel: t(`${KEY}.actions.new_key`),
        })
        if (ok) renewKey.mutate(currentKeyId)
      },
    }
  } else if (status !== 'checking') {
    action = { label: t(`${KEY}.actions.check`), run: () => check.mutate() }
  }

  return (
    <Item className={cn('rounded-none border-0 px-3.5 py-3', className)}>
      <ItemMedia variant="icon">
        <ZapIcon />
      </ItemMedia>
      <ItemContent>
        <ItemTitle>
          {t(`${KEY}.title`)}
          <Badge variant={BADGES[status]}>
            {status === 'checking' && <Loader2Icon className="animate-spin" />}
            {t(`${KEY}.status.${status}`)}
          </Badge>
        </ItemTitle>
        <ItemDescription className="line-clamp-none">{t(`${KEY}.description`)}</ItemDescription>
        {status !== 'working' && status !== 'checking' && (
          <p
            className={cn(
              'text-base',
              BADGES[status] === 'destructive' ? 'text-destructive' : 'text-muted-foreground',
            )}
            role="status"
          >
            {t(`${KEY}.help.${status}`)}
          </p>
        )}
        {key && (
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
      {action && canSync && (
        <ItemActions>
          <Button
            type="button"
            size="sm"
            variant={status === 'sync_off' ? 'default' : 'outline'}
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
