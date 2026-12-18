import type { WebhookDelivery, WebhookEndpoint } from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import { useStoreSettings } from './use-store-settings'
import { useWebhookDelivery } from './use-webhook-endpoints'

// Storefront sync is a webhook endpoint at the Spree Next.js storefront, which
// clears its cache on each event. Merchants only ever see "storefront sync".

/** Where the Spree Next.js storefront receives webhooks, on its own origin. */
export const STOREFRONT_WEBHOOK_PATH = '/api/webhooks/spree'

/** The name of the endpoint the dashboard connects, which is how it finds it again. */
export const STOREFRONT_WEBHOOK_NAME = 'Storefront'

/** The events the storefront clears its cache on. */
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
 * endpoints. An endpoint at an old storefront URL only counts when the
 * dashboard connected it (it carries {@link STOREFRONT_WEBHOOK_NAME}), so one
 * added for a staging storefront is left alone.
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

export type StorefrontSyncHealth =
  | 'off'
  | 'needs_update'
  | 'paused'
  | 'checking'
  | 'unknown'
  | 'working'
  | 'key_missing'
  | 'key_mismatch'
  | 'unsupported'
  | 'unreachable'

export function receiving(endpoint: WebhookEndpoint) {
  return endpoint.active && !endpoint.disabled_at
}

/**
 * How storefront sync is doing, from the endpoint's state and its latest
 * answered delivery. The storefront answers 503 without a key and 401 with
 * a different one. Null without a storefront URL.
 */
export function storefrontSyncHealth(
  state: StorefrontWebhookState,
  delivery: WebhookDelivery | null | undefined,
  checking = false,
): StorefrontSyncHealth | null {
  const { status, endpoint } = state
  if (status === 'not_configured') return null
  if (status === 'not_connected' || !endpoint) return 'off'
  if (status !== 'connected') return 'needs_update'
  if (!receiving(endpoint)) return 'paused'
  if (checking) return 'checking'
  if (!delivery?.delivered_at) return 'unknown'
  if (delivery.success) return 'working'
  if (delivery.response_code === 503) return 'key_missing'
  if (delivery.response_code === 401) return 'key_mismatch'
  if (delivery.response_code === 404) return 'unsupported'
  return 'unreachable'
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

async function sendTest(endpoint: WebhookEndpoint) {
  if (!receiving(endpoint)) return null
  return (await adminClient.webhookEndpoints.sendTest(endpoint.id)).id
}

/**
 * Turns storefront sync on for the storefront URL, and checks it with a test
 * event. It reads the endpoints at that moment, then creates the endpoint,
 * moves the one left at an old storefront URL (which keeps its key), or adds
 * the events it misses.
 */
async function syncStorefront(storefrontUrl: string) {
  const { status, url, endpoint, subscriptions } = storefrontWebhookState(
    storefrontUrl,
    await listAllWebhookEndpoints(),
  )
  let synced: WebhookEndpoint
  if (status === 'not_connected' || !endpoint) {
    synced = await adminClient.webhookEndpoints.create({
      name: STOREFRONT_WEBHOOK_NAME,
      url: url as string,
      subscriptions,
    })
  } else if (status === 'outdated') {
    synced = await adminClient.webhookEndpoints.update(endpoint.id, {
      url: url as string,
      subscriptions,
    })
  } else if (status === 'incomplete') {
    synced = await adminClient.webhookEndpoints.update(endpoint.id, { subscriptions })
  } else {
    synced = endpoint
  }
  return { endpoint: synced, deliveryId: await sendTest(synced) }
}

/**
 * What this browser session knows about storefront sync beyond the API: the
 * key, which Spree shows only when it creates the endpoint, and the test
 * event being checked. It outlives the sheet or page that started it.
 */
interface StorefrontSyncSession {
  endpointId: string
  key: string | null
  deliveryId: string | null
}

function useSessionKey() {
  return useResourceKey('storefront-sync-session')
}

function useRecordSession() {
  const queryClient = useQueryClient()
  const sessionKey = useSessionKey()
  return ({ endpoint, deliveryId }: { endpoint: WebhookEndpoint; deliveryId: string | null }) =>
    queryClient.setQueryData<StorefrontSyncSession | null>(sessionKey, (previous) => ({
      endpointId: endpoint.id,
      key:
        endpoint.secret_key ?? (previous?.endpointId === endpoint.id ? previous.key : null) ?? null,
      deliveryId,
    }))
}

/**
 * Storefront sync for the store's storefront URL: its endpoint, how it is
 * doing, and the key when this session created it. Undefined while loading.
 */
export function useStorefrontSync({ enabled = true }: { enabled?: boolean } = {}) {
  const { data: store } = useStoreSettings()
  const { data: endpoints } = useQuery({
    queryKey: useResourceKey('webhook-endpoints', 'storefront'),
    queryFn: listAllWebhookEndpoints,
    enabled,
  })
  const { data: session } = useQuery<StorefrontSyncSession | null>({
    queryKey: useSessionKey(),
    queryFn: () => null,
    staleTime: Number.POSITIVE_INFINITY,
    gcTime: Number.POSITIVE_INFINITY,
  })

  const state = store && endpoints ? storefrontWebhookState(store.storefront_url, endpoints) : null
  const endpointId = state?.status === 'connected' ? state.endpoint?.id : undefined
  const own = session && session.endpointId === endpointId ? session : null

  const { data: tested, awaitingDelivery } = useWebhookDelivery(
    endpointId,
    own?.deliveryId ?? undefined,
    { untilDelivered: true },
  )
  const { data: latest } = useQuery({
    queryKey: useResourceKey('webhook-endpoints', endpointId, 'latest-delivery'),
    queryFn: async () => {
      const { data } = await adminClient.webhookEndpoints.deliveries.list(endpointId as string, {
        sort: '-created_at',
        limit: 10,
      })
      return data.find((delivery) => delivery.delivered_at) ?? null
    },
    enabled: enabled && !!endpointId && !own?.deliveryId,
  })

  if (!state) return undefined
  const delivery = own?.deliveryId ? tested : latest
  return {
    state,
    health: storefrontSyncHealth(state, delivery, awaitingDelivery),
    key: own?.key ?? null,
  }
}

/** Turns storefront sync on, or brings it up to date, and checks it. */
export function useSyncStorefront() {
  const record = useRecordSession()
  return useResourceMutation<Awaited<ReturnType<typeof syncStorefront>>, Error, string>({
    mutationFn: syncStorefront,
    invalidate: [['webhook-endpoints']],
    successMessage: false,
    errorMessage: i18n.t('admin.pages.settings.storefront.sync.errors.turn_on_failed'),
    showValidationErrors: true,
    onSuccess: record,
  })
}

/** Sends a test event, whose answer the sync status then shows. */
export function useCheckStorefrontSync() {
  const record = useRecordSession()
  return useResourceMutation<string | null, Error, WebhookEndpoint>({
    mutationFn: sendTest,
    successMessage: false,
    errorMessage: i18n.t('admin.pages.settings.storefront.sync.errors.check_failed'),
    onSuccess: (deliveryId, endpoint) => record({ endpoint, deliveryId }),
  })
}

/**
 * Gives storefront sync a new key, for when the storefront has none and the
 * old one can no longer be shown. Spree has no way to roll a key, so this
 * deletes the endpoint and creates it again, which frees its address first.
 */
export function useNewStorefrontSyncKey() {
  const record = useRecordSession()
  return useResourceMutation<
    Awaited<ReturnType<typeof syncStorefront>>,
    Error,
    { storefrontUrl: string; endpoint: WebhookEndpoint }
  >({
    mutationFn: async ({ storefrontUrl, endpoint }) => {
      const current = await adminClient.webhookEndpoints.get(endpoint.id)
      await adminClient.webhookEndpoints.delete(current.id)
      const created = await adminClient.webhookEndpoints.create({
        name: STOREFRONT_WEBHOOK_NAME,
        url: storefrontWebhookState(storefrontUrl, []).url as string,
        subscriptions: storefrontSubscriptions(current),
      })
      return { endpoint: created, deliveryId: await sendTest(created) }
    },
    invalidate: [['webhook-endpoints']],
    successMessage: false,
    errorMessage: i18n.t('admin.pages.settings.storefront.sync.errors.new_key_failed'),
    showValidationErrors: true,
    onSuccess: record,
  })
}
