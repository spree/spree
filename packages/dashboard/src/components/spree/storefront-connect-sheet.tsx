import type { Store } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Button,
  CopyToClipboardButton,
  ExternalLink,
  Input,
  Item,
  Label,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
  Skeleton,
  toastManager,
} from '@spree/dashboard-ui'
import { EyeIcon, EyeOffIcon } from '@spree/dashboard-ui/icons'
import { Link, useRouter } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useStorefrontPublishableKey } from '../../hooks/use-api-keys'
import { useOnSheetOpen } from '../../hooks/use-on-sheet-open'
import { useConnectStorefront } from '../../hooks/use-store-settings'
import { useSyncStorefront } from '../../hooks/use-storefront-sync'
import { StorefrontSyncCard } from './storefront-sync-card'

const STOREFRONT_REPOSITORY_URL = 'https://github.com/spree/storefront'
const STOREFRONT_DEMO_URL = 'https://demo.spreecommerce.org'
const STOREFRONT_DOCS_URL = 'https://spreecommerce.org/docs/developer/storefront/nextjs/quickstart'

// Mirrors Spree::Admin::StorefrontHelper#vercel_deploy_url: clone the official
// Next.js storefront with the store's credentials prefilled, and come back to
// `returnUrl` after a successful deploy.
function vercelDeployUrl(
  store: Store,
  token: string,
  envDescription: string,
  returnUrl: string,
): string {
  const params = new URLSearchParams({
    'repository-url': STOREFRONT_REPOSITORY_URL,
    'project-name': `${store.code}-storefront`,
    'repository-name': `${store.code}-storefront`,
    env: 'SPREE_API_URL,SPREE_PUBLISHABLE_KEY',
    envDefaults: JSON.stringify({
      SPREE_API_URL: store.api_url,
      SPREE_PUBLISHABLE_KEY: token,
    }),
    envDescription,
    envLink: `${STOREFRONT_REPOSITORY_URL}#readme`,
    'redirect-url': returnUrl,
  })
  return `https://vercel.com/new/clone?${params.toString()}`
}

// Normalize user or Vercel-callback input (possibly a bare host like
// my-shop.vercel.app) to an origin string, mirroring the backend's
// normalize_origin. Returns null when it's not a valid http(s) URL.
export function normalizeOrigin(raw: string): string | null {
  const trimmed = raw.trim()
  if (!trimmed) return null

  const candidate = /^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`
  try {
    return new URL(candidate).origin
  } catch {
    return null
  }
}

function VercelMark() {
  return (
    <svg viewBox="0 0 76 65" className="size-3.5 fill-current" aria-hidden="true">
      <path d="M37.59.25l36.95 64H.64l36.95-64z" />
    </svg>
  )
}

interface StorefrontConnectSheetProps {
  /** The current store — the caller guards loading, so this is always present. */
  store: Store
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Prefill for the storefront URL field — e.g. the Vercel callback's deployment-url. */
  initialUrl?: string
}

export function StorefrontConnectSheet({
  store,
  open,
  onOpenChange,
  initialUrl,
}: StorefrontConnectSheetProps) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const router = useRouter()
  const [url, setUrl] = useState(() => initialUrl ?? store.storefront_url ?? '')
  // The sheet also opens from the sidebar checklist on any page, but only the
  // Getting Started page picks up Vercel's callback and reopens it.
  const returnUrl =
    window.location.origin +
    router.buildLocation({
      to: '/$storeId/getting-started',
      params: { storeId },
      search: { task: 'setup_storefront' },
    }).publicHref
  const [showKey, setShowKey] = useState(false)

  const {
    data: publishableKey,
    isLoading: keyLoading,
    isError: keyError,
    refetch: refetchKey,
  } = useStorefrontPublishableKey({ enabled: open })
  const token = publishableKey?.plaintext_token ?? ''
  // The cached key never goes stale by itself, and the warning below reads
  // a setting another session may have changed.
  useOnSheetOpen(open, () => {
    if (publishableKey) refetchKey()
  })

  const connect = useConnectStorefront()
  const sync = useSyncStorefront()
  const { permissions } = usePermissions()
  const canSync =
    permissions.can('create', Subject.WebhookEndpoint) &&
    permissions.can('update', Subject.WebhookEndpoint)
  // Set once saving turned storefront sync on with a new key, which the
  // storefront needs and Spree shows only now.
  const [showSync, setShowSync] = useState(false)

  const handleSave = () => {
    const origin = normalizeOrigin(url)
    if (!origin) {
      toastManager.add({
        type: 'error',
        title: t('admin.pages.getting_started.storefront_sheet.invalid_url'),
      })
      return
    }

    connect.mutate(origin, {
      onSuccess: async () => {
        toastManager.add({
          type: 'success',
          title: t('admin.pages.getting_started.storefront_sheet.saved', { url: origin }),
        })
        // A failure leaves the sync card's Turn on button to try again.
        const synced = canSync ? await sync.mutateAsync(origin).catch(() => null) : null
        if (synced?.endpoint.secret_key) setShowSync(true)
        else onOpenChange(false)
      },
      onError: (error) => {
        toastManager.add({
          type: 'error',
          title: error instanceof Error ? error.message : String(error),
        })
      },
    })
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className="flex w-full flex-col gap-6 overflow-y-auto sm:max-w-lg">
        <SheetHeader>
          <SheetTitle>{t('admin.pages.getting_started.storefront_sheet.title')}</SheetTitle>
          <SheetDescription>
            {t('admin.pages.getting_started.storefront_sheet.description')}
          </SheetDescription>
        </SheetHeader>

        <div className="flex flex-col gap-6 px-5">
          <div className="flex flex-col gap-2">
            <Label>{t('admin.pages.getting_started.storefront_sheet.api_url_label')}</Label>
            <div className="flex items-center gap-1">
              <Input readOnly value={store.api_url} spellCheck={false} />
              <CopyToClipboardButton
                value={store.api_url}
                aria-label={t('admin.actions.copy')}
                variant="ghost"
                size="icon"
              />
            </div>
          </div>

          <div className="flex flex-col gap-2">
            <Label>{t('admin.pages.getting_started.storefront_sheet.publishable_key_label')}</Label>
            {keyLoading ? (
              <Skeleton className="h-9" />
            ) : keyError ? (
              <div className="flex items-center gap-3">
                <p className="text-destructive text-base">
                  {t('admin.pages.getting_started.storefront_sheet.key_error')}
                </p>
                <Button type="button" variant="outline" size="sm" onClick={() => refetchKey()}>
                  {t('admin.components.error_state.retry')}
                </Button>
              </div>
            ) : (
              <div className="flex items-center gap-1">
                <Input
                  readOnly
                  type={showKey ? 'text' : 'password'}
                  value={token}
                  spellCheck={false}
                />
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  aria-label={showKey ? t('admin.actions.hide') : t('admin.actions.show')}
                  onClick={() => setShowKey((visible) => !visible)}
                >
                  {showKey ? <EyeOffIcon className="size-4" /> : <EyeIcon className="size-4" />}
                </Button>
                <CopyToClipboardButton
                  value={token}
                  aria-label={t('admin.actions.copy')}
                  variant="ghost"
                  size="icon"
                />
              </div>
            )}
            {publishableKey?.server_side && (
              <p className="text-muted-foreground text-sm">
                {t('admin.pages.getting_started.storefront_sheet.server_side_key_help')}{' '}
                <Link to="/$storeId/settings/api-keys" params={{ storeId }} className="link">
                  {t('admin.settings_nav.items.api_keys')}
                </Link>
              </p>
            )}
          </div>

          <Item variant="outline" className="flex-col items-stretch gap-2">
            <p className="font-medium text-base">
              {t('admin.pages.getting_started.storefront_sheet.deploy_title')}
            </p>
            <p className="text-muted-foreground text-base">
              {t('admin.pages.getting_started.storefront_sheet.deploy_copy')}
            </p>
            <div>
              {/* Vercel's brand deploy button: black with the triangle mark
                  (inverted in dark mode), matching vercel.com/button. */}
              <Button
                asChild
                disabled={!token}
                className="bg-black text-white hover:bg-black/85 dark:bg-white dark:text-black dark:hover:bg-white/85"
              >
                <a
                  href={
                    token
                      ? vercelDeployUrl(
                          store,
                          token,
                          t('admin.pages.getting_started.storefront_sheet.env_description'),
                          returnUrl,
                        )
                      : undefined
                  }
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  <VercelMark />
                  {t('admin.pages.getting_started.storefront_sheet.deploy_button')}
                </a>
              </Button>
            </div>
            <div className="mt-1 flex items-center gap-4">
              <ExternalLink href={STOREFRONT_DEMO_URL}>
                {t('admin.pages.getting_started.storefront_sheet.see_online_demo')}
              </ExternalLink>
              <ExternalLink href={STOREFRONT_DOCS_URL}>
                {t('admin.pages.getting_started.storefront_sheet.local_installation_instructions')}
              </ExternalLink>
            </div>
          </Item>

          <form
            className="flex flex-col gap-3"
            onSubmit={(event) => {
              event.preventDefault()
              handleSave()
            }}
          >
            <div className="flex flex-col gap-2">
              <Label htmlFor="storefront-url">
                {t('admin.pages.getting_started.storefront_sheet.storefront_url_label')}
              </Label>
              <Input
                id="storefront-url"
                value={url}
                onChange={(event) => setUrl(event.target.value)}
                placeholder={t(
                  'admin.pages.getting_started.storefront_sheet.storefront_url_placeholder',
                )}
                spellCheck={false}
              />
              <p className="text-muted-foreground text-base">
                {t('admin.pages.getting_started.storefront_sheet.storefront_url_help')}
              </p>
            </div>
            <div>
              <Button type="submit" disabled={!url.trim() || connect.isPending || sync.isPending}>
                {t('admin.pages.getting_started.storefront_sheet.save')}
              </Button>
            </div>
          </form>

          {showSync && (
            <div className="overflow-hidden rounded-card border border-border-card">
              <StorefrontSyncCard />
            </div>
          )}
        </div>
      </SheetContent>
    </Sheet>
  )
}
