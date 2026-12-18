import type { WebhookDelivery, WebhookEndpoint } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  Badge,
  Button,
  Card,
  CopyToClipboardButton,
  cn,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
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
import {
  AlertTriangleIcon,
  CircleAlertIcon,
  CircleCheckIcon,
  Loader2Icon,
  WebhookIcon,
} from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  type StorefrontWebhookState,
  useConnectStorefrontWebhook,
  useStorefrontWebhook,
  useUpdateStorefrontWebhook,
} from '../../hooks/use-storefront-webhook'
import {
  useSendTestWebhook,
  useToggleWebhookEndpoint,
  useWebhookDelivery,
} from '../../hooks/use-webhook-endpoints'

const KEY = 'admin.pages.settings.storefront.webhook'

/**
 * Offers to connect the webhook that keeps the Next.js storefront's caches
 * in sync, once the store has a storefront URL, and shows the connected
 * endpoint with a test action. Renders nothing without a storefront URL.
 */
export function StorefrontWebhookCard({
  hideWhenConnected = false,
  framed = false,
  className,
}: {
  /** For the webhooks list, where the connected endpoint is already a row. */
  hideWhenConnected?: boolean
  /** Draws its own card, for a page with no card to sit in. */
  framed?: boolean
  className?: string
}) {
  const { permissions } = usePermissions()
  const canRead = permissions.can('read', Subject.WebhookEndpoint)
  const data = useStorefrontWebhook({ enabled: canRead })
  // Kept apart from the query: the reveal must outlive the refetch that
  // follows the create, whose endpoint no longer carries the secret.
  const [created, setCreated] = useState<WebhookEndpoint | null>(null)

  if (!data || data.status === 'not_configured') return null
  if (hideWhenConnected && data.status === 'connected' && !created) return null

  return (
    <>
      {framed ? (
        <Card className="gap-0 p-0">
          <StorefrontWebhookItem
            storefrontWebhook={data}
            onCreated={setCreated}
            className={className}
          />
        </Card>
      ) : (
        <StorefrontWebhookItem
          storefrontWebhook={data}
          onCreated={setCreated}
          className={className}
        />
      )}
      <StorefrontWebhookSecretDialog endpoint={created} onClose={() => setCreated(null)} />
    </>
  )
}

function StorefrontWebhookItem({
  storefrontWebhook,
  onCreated,
  className,
}: {
  storefrontWebhook: StorefrontWebhookState
  onCreated: (endpoint: WebhookEndpoint) => void
  className?: string
}) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const confirm = useConfirm()
  const { permissions } = usePermissions()
  const connect = useConnectStorefrontWebhook()
  const update = useUpdateStorefrontWebhook()
  const toggle = useToggleWebhookEndpoint()
  const { status, endpoint, url } = storefrontWebhook

  // The state is the one the merchant saw, so Replace deletes only the
  // endpoint they confirmed, even if another one has qualified since.
  async function handleConnect() {
    const created = await connect.mutateAsync(storefrontWebhook).catch(() => undefined)
    if (created) onCreated(created)
  }

  async function handleReplace() {
    const ok = await confirm({
      title: t(`${KEY}.replace_confirm.title`),
      message: t(`${KEY}.replace_confirm.message`, { url: endpoint?.url }),
      variant: 'destructive',
      confirmLabel: t(`${KEY}.actions.replace`),
    })
    if (ok) await handleConnect()
  }

  const busy = connect.isPending || update.isPending
  const receiving = !!endpoint && endpoint.active && !endpoint.disabled_at
  const canEnable = !!endpoint && !receiving && permissions.can('update', Subject.WebhookEndpoint)
  const disabledBadge = endpoint && !receiving && (
    <Badge variant="destructive">{t('admin.pages.settings.webhooks.health.disabled')}</Badge>
  )
  const enableButton = canEnable && (
    <Button
      type="button"
      variant="outline"
      size="sm"
      disabled={toggle.isPending}
      onClick={() => toggle.mutate({ id: endpoint.id, active: true })}
    >
      {t('admin.pages.settings.webhooks.actions.enable')}
    </Button>
  )

  if (status === 'connected' && endpoint) {
    return (
      <Item className={cn('rounded-none border-0 px-3.5 py-3', className)}>
        <ItemMedia variant="icon">
          <WebhookIcon />
        </ItemMedia>
        <ItemContent>
          <ItemTitle>
            {t(`${KEY}.connected_title`)}
            {disabledBadge || <Badge variant="success">{t('admin.fields.active.label')}</Badge>}
          </ItemTitle>
          <ItemDescription className="break-all">
            <Link
              to="/$storeId/settings/webhooks/$webhookEndpointId"
              params={{ storeId, webhookEndpointId: endpoint.id }}
              className="link"
            >
              {endpoint.url}
            </Link>
          </ItemDescription>
          <TestDelivery endpoint={endpoint} />
        </ItemContent>
        {enableButton && <ItemActions>{enableButton}</ItemActions>}
      </Item>
    )
  }

  const canCreate = permissions.can('create', Subject.WebhookEndpoint)
  const canUpdate = permissions.can('update', Subject.WebhookEndpoint)
  const canReplace = canCreate && permissions.can('destroy', Subject.WebhookEndpoint)

  return (
    <Item className={cn('rounded-none border-0 px-3.5 py-3', className)}>
      <ItemMedia variant="icon">
        <WebhookIcon />
      </ItemMedia>
      <ItemContent>
        <ItemTitle>
          {status === 'outdated'
            ? t(`${KEY}.outdated_title`)
            : status === 'incomplete'
              ? t(`${KEY}.incomplete_title`)
              : t(`${KEY}.prompt_title`)}
          {disabledBadge}
        </ItemTitle>
        <ItemDescription className="break-words">
          {status === 'outdated'
            ? t(`${KEY}.outdated_description`, { old_url: endpoint?.url, url })
            : status === 'incomplete'
              ? t(`${KEY}.incomplete_description`, { url })
              : t(`${KEY}.prompt_description`)}
        </ItemDescription>
      </ItemContent>
      <ItemActions>
        {enableButton}
        {status === 'outdated' && canReplace && (
          <Button type="button" variant="outline" size="sm" disabled={busy} onClick={handleReplace}>
            {t(`${KEY}.actions.replace`)}
          </Button>
        )}
        {status === 'outdated' && canUpdate && (
          <Button
            type="button"
            size="sm"
            disabled={busy}
            onClick={() => update.mutate(storefrontWebhook)}
          >
            {t(`${KEY}.actions.update`)}
          </Button>
        )}
        {status === 'incomplete' && canUpdate && (
          <Button
            type="button"
            size="sm"
            disabled={busy}
            onClick={() => update.mutate(storefrontWebhook)}
          >
            {t(`${KEY}.actions.add_events`)}
          </Button>
        )}
        {status === 'not_connected' && canCreate && (
          <Button type="button" size="sm" disabled={busy} onClick={handleConnect}>
            {t(`${KEY}.actions.connect`)}
          </Button>
        )}
      </ItemActions>
    </Item>
  )
}

/**
 * Shows the new endpoint's secret once, with where to set it, and lets the
 * merchant send a test event and see the storefront answer before leaving.
 */
function StorefrontWebhookSecretDialog({
  endpoint,
  onClose,
}: {
  endpoint: WebhookEndpoint | null
  onClose: () => void
}) {
  const { t } = useTranslation()
  const secret = endpoint?.secret_key ?? ''

  return (
    <Dialog open={!!endpoint} onOpenChange={(open) => !open && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t(`${KEY}.secret_title`)}</DialogTitle>
          <DialogDescription>{t(`${KEY}.secret_description`)}</DialogDescription>
        </DialogHeader>
        <DialogBody className="flex flex-col gap-4">
          <Alert variant="warning">
            <AlertTriangleIcon />
            <AlertDescription>{t(`${KEY}.secret_once`)}</AlertDescription>
          </Alert>
          <div className="flex flex-col gap-2">
            <Label htmlFor="storefront-webhook-secret">SPREE_WEBHOOK_SECRET</Label>
            <div className="flex items-center gap-1">
              <Input
                id="storefront-webhook-secret"
                readOnly
                value={secret}
                spellCheck={false}
                className="font-mono"
              />
              <CopyToClipboardButton
                value={secret}
                aria-label={t('admin.actions.copy')}
                variant="ghost"
                size="icon"
              />
            </div>
          </div>
          {endpoint && <TestDelivery endpoint={endpoint} />}
        </DialogBody>
        <DialogFooter>
          <Button onClick={onClose}>{t('admin.actions.done')}</Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

/** A "Send test event" button and what the storefront answered. */
function TestDelivery({ endpoint }: { endpoint: WebhookEndpoint }) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const sendTest = useSendTestWebhook()
  const [deliveryId, setDeliveryId] = useState<string>()
  const { data: delivery, awaitingDelivery } = useWebhookDelivery(endpoint.id, deliveryId, {
    untilDelivered: true,
  })

  if (!permissions.can('update', Subject.WebhookEndpoint)) return null

  const waiting = sendTest.isPending || awaitingDelivery

  return (
    <div className="flex flex-col items-start gap-2 pt-1">
      <Button
        type="button"
        variant="outline"
        size="sm"
        disabled={waiting || !endpoint.active || !!endpoint.disabled_at}
        onClick={() =>
          sendTest
            .mutateAsync(endpoint.id)
            .then((sent) => setDeliveryId(sent.id))
            .catch(() => undefined)
        }
      >
        {waiting && <Loader2Icon className="size-4 animate-spin" />}
        {t(`${KEY}.actions.send_test`)}
      </Button>
      {waiting && deliveryId && (
        <p className="text-muted-foreground text-base" role="status">
          {t(`${KEY}.test.waiting`)}
        </p>
      )}
      {!waiting &&
        deliveryId &&
        (delivery?.delivered_at ? (
          <TestDeliveryResult delivery={delivery} />
        ) : (
          <p className="text-muted-foreground text-base" role="status">
            {t(`${KEY}.test.no_answer`)}
          </p>
        ))}
    </div>
  )
}

function TestDeliveryResult({ delivery }: { delivery: WebhookDelivery }) {
  const { t } = useTranslation()
  const code = delivery.response_code

  if (delivery.success) {
    return (
      <p className="flex items-center gap-1.5 text-base text-success" role="status">
        <CircleCheckIcon className="size-4 shrink-0" />
        {t(`${KEY}.test.success`, { code })}
      </p>
    )
  }

  let message: string
  if (code === 503) message = t(`${KEY}.test.secret_missing`)
  else if (code === 401) message = t(`${KEY}.test.secret_mismatch`)
  else if (code === 404) message = t(`${KEY}.test.not_found`)
  else if (code) message = t(`${KEY}.test.failed`, { code })
  else
    message = t(`${KEY}.test.unreachable`, {
      error: delivery.request_errors ?? delivery.error_type ?? '',
    })

  return (
    <p className="flex items-start gap-1.5 text-base text-destructive" role="alert">
      <CircleAlertIcon className="mt-0.5 size-4 shrink-0" />
      {message}
    </p>
  )
}
