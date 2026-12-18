import type { WebhookEndpoint } from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { toastManager } from '@spree/dashboard-ui'
import { useQuery } from '@tanstack/react-query'
import i18n from 'i18next'
import { useStoreSettings } from './use-store-settings'

/** Where the Spree Next.js storefront receives webhooks, on its own origin. */
export const STOREFRONT_WEBHOOK_PATH = '/api/webhooks/spree'

/** The name of the endpoint the dashboard connects, which is how it finds it again. */
export const STOREFRONT_WEBHOOK_NAME = 'Storefront'

/** The events the storefront refreshes its caches on. */
export const STOREFRONT_WEBHOOK_SUBSCRIPTIONS = [
  'product.created',
  'product.updated',
  'product.deleted',
  'product.activated',
  'product.approved',
  'product.drafted',
  'product.archived',
  'collection.published',
  'collection.unpublished',
  'product_collection.created',
  'product_collection.deleted',
  'store.updated',
]

export type StorefrontWebhookStatus =
  | 'not_configured'
  | 'not_connected'
  | 'connected'
  | 'incomplete'
  | 'outdated'

export interface StorefrontWebhookState {
  status: StorefrontWebhookStatus
  /** The storefront's webhook URL, or null without a storefront URL. */
  url: string | null
  /** The endpoint at {@link url}, or, when outdated, the one left at an old storefront URL. */
  endpoint: WebhookEndpoint | null
  /** The events the endpoint should receive: the storefront's, plus any it already had. */
  subscriptions: string[]
}

/** Mirrors `Spree::Event.matches?`: `*` matches any run of characters. */
function matches(event: string, pattern: string) {
  if (!pattern.includes('*')) return event === pattern
  const escaped = pattern.split('*').map((part) => part.replace(/[.+?^${}()|[\]\\]/g, '\\$&'))
  return new RegExp(`^${escaped.join('.*')}$`).test(event)
}

/** Whether an endpoint receives the event. No subscriptions means every event. */
export function subscribedTo(subscriptions: string[], event: string) {
  return subscriptions.length === 0 || subscriptions.some((pattern) => matches(event, pattern))
}

/**
 * Where the store's storefront stands, from its URL and the store's webhook
 * endpoints. An endpoint at an old storefront URL is only offered for moving
 * or replacing when the dashboard connected it (it carries
 * {@link STOREFRONT_WEBHOOK_NAME}), so one added for a staging storefront is
 * left alone.
 */
export function storefrontWebhookState(
  storefrontUrl: string | null | undefined,
  endpoints: WebhookEndpoint[],
): StorefrontWebhookState {
  const url = storefrontUrl
    ? `${storefrontUrl.replace(/\/+$/, '')}${STOREFRONT_WEBHOOK_PATH}`
    : null
  if (!url) {
    return { status: 'not_configured', url, endpoint: null, subscriptions: [] }
  }

  const current = endpoints.find((endpoint) => endpoint.url === url)
  const outdated = current
    ? undefined
    : endpoints
        .filter(
          (endpoint) =>
            endpoint.name === STOREFRONT_WEBHOOK_NAME &&
            endpoint.url.endsWith(STOREFRONT_WEBHOOK_PATH),
        )
        .sort((a, b) => b.created_at.localeCompare(a.created_at))[0]
  const endpoint = current ?? outdated ?? null

  let status: StorefrontWebhookStatus = 'not_connected'
  if (current) {
    const complete = STOREFRONT_WEBHOOK_SUBSCRIPTIONS.every((event) =>
      subscribedTo(current.subscriptions, event),
    )
    status = complete ? 'connected' : 'incomplete'
  } else if (outdated) {
    status = 'outdated'
  }

  return { status, url, endpoint, subscriptions: storefrontSubscriptions(endpoint) }
}

/** The storefront's events plus the endpoint's own. One that receives every event keeps doing so. */
function storefrontSubscriptions(endpoint: WebhookEndpoint | null) {
  if (!endpoint) return STOREFRONT_WEBHOOK_SUBSCRIPTIONS
  if (endpoint.subscriptions.length === 0) return []
  return [...new Set([...endpoint.subscriptions, ...STOREFRONT_WEBHOOK_SUBSCRIPTIONS])]
}

/**
 * Every webhook endpoint of the store. The endpoint at the storefront URL may
 * sit on any page, so all are read.
 */
async function listAllWebhookEndpoints() {
  const endpoints: WebhookEndpoint[] = []
  for (let page = 1; ; page++) {
    const response = await adminClient.webhookEndpoints.list({ page, limit: 100 })
    endpoints.push(...response.data)
    if (!response.meta.next) return endpoints
  }
}

/**
 * The endpoint as it is now: another admin may have changed it since the card
 * loaded. One that moved elsewhere is refused, so an action never sends data
 * to an address the merchant did not see. The failed mutation refreshes the
 * card.
 */
async function currentEndpoint(endpoint: WebhookEndpoint) {
  const current = await adminClient.webhookEndpoints.get(endpoint.id)
  if (current.url !== endpoint.url) throw new Error('The storefront webhook endpoint moved')
  return current
}

/** The storefront webhook's state, or undefined while the store or its endpoints load. */
export function useStorefrontWebhook({ enabled = true }: { enabled?: boolean } = {}) {
  const { data: store } = useStoreSettings()
  const { data: endpoints } = useQuery({
    queryKey: useResourceKey('webhook-endpoints', 'storefront'),
    queryFn: listAllWebhookEndpoints,
    enabled,
  })

  if (!store || !endpoints) return undefined
  return storefrontWebhookState(store.storefront_url, endpoints)
}

/**
 * Creates the storefront's endpoint, then deletes the outdated one the
 * merchant confirmed replacing, if any. The new endpoint carries its secret
 * once, so it is returned even when that delete fails.
 */
export function useConnectStorefrontWebhook() {
  return useResourceMutation<WebhookEndpoint, Error, StorefrontWebhookState>({
    mutationFn: async ({ url, status, endpoint }) => {
      const replaced = status === 'outdated' && endpoint ? await currentEndpoint(endpoint) : null
      const created = await adminClient.webhookEndpoints.create({
        name: STOREFRONT_WEBHOOK_NAME,
        url: url as string,
        subscriptions: storefrontSubscriptions(replaced),
        // A paused endpoint's successor stays paused.
        active: replaced?.active ?? true,
      })
      if (replaced) {
        await adminClient.webhookEndpoints.delete(replaced.id).catch(() =>
          toastManager.add({
            type: 'error',
            title: i18n.t('admin.pages.settings.storefront.webhook.replace_failed', {
              url: replaced.url,
            }),
          }),
        )
      }
      return created
    },
    invalidate: [['webhook-endpoints']],
    // The secret dialog follows instead of a toast.
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_create'),
    // No form shows a field error, so a refused URL needs the toast.
    showValidationErrors: true,
  })
}

/**
 * Points the endpoint at an old storefront URL to the current one, or adds the
 * events the endpoint at the storefront URL misses. It keeps its secret.
 */
export function useUpdateStorefrontWebhook() {
  return useResourceMutation<WebhookEndpoint, Error, StorefrontWebhookState>({
    mutationFn: async ({ endpoint, url, status }) => {
      const current = await currentEndpoint(endpoint as WebhookEndpoint)
      const subscriptions = storefrontSubscriptions(current)
      // Adding events never changes where the endpoint sends.
      return adminClient.webhookEndpoints.update(
        current.id,
        status === 'outdated' ? { url: url as string, subscriptions } : { subscriptions },
      )
    },
    invalidate: [['webhook-endpoints']],
    successMessage: i18n.t('admin.settings.webhooks.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
    showValidationErrors: true,
  })
}
