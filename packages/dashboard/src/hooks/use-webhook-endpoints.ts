import type {
  WebhookDelivery,
  WebhookEndpoint,
  WebhookEndpointCreateParams,
  WebhookEndpointUpdateParams,
} from '@spree/admin-sdk'
import {
  adminClient,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import { STOREFRONT_WEBHOOK_QUERY_RESOURCE } from './use-storefront-webhook'

/**
 * Every event a webhook endpoint can subscribe to, extensions' included.
 * Fixed per server boot, so it is cached for the session.
 */
export function useWebhookEventCatalog() {
  return useQuery({
    queryKey: useResourceKey('webhook-events'),
    queryFn: () => adminClient.webhookEvents.list(),
    staleTime: 30 * 60 * 1000,
  })
}

export function useWebhookEndpoint(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('webhook-endpoints', id ?? 'noop'),
    queryFn: () => adminClient.webhookEndpoints.get(id as string),
    enabled: !!id,
  })
}

export function useCreateWebhookEndpoint() {
  return useResourceMutation<WebhookEndpoint, Error, WebhookEndpointCreateParams>({
    mutationFn: (params) => adminClient.webhookEndpoints.create(params),
    invalidate: [['webhook-endpoints'], [STOREFRONT_WEBHOOK_QUERY_RESOURCE]],
    // The creator wants the dedicated "save your secret" sheet, not a toast,
    // because the secret_key in the response is only revealed once.
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

export function useUpdateWebhookEndpoint(id: string) {
  return useResourceMutation<WebhookEndpoint, Error, WebhookEndpointUpdateParams>({
    mutationFn: (params) => adminClient.webhookEndpoints.update(id, params),
    invalidate: [
      ['webhook-endpoints'],
      ['webhook-endpoints', id],
      [STOREFRONT_WEBHOOK_QUERY_RESOURCE],
    ],
    successMessage: i18n.t('admin.settings.webhooks.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useDeleteWebhookEndpoint() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.webhookEndpoints.delete(id),
    invalidate: [['webhook-endpoints'], [STOREFRONT_WEBHOOK_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.settings.webhooks.messages.removed'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('webhook-endpoints', id) })
    },
  })
}

export function useToggleWebhookEndpoint() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<WebhookEndpoint, Error, { id: string; active: boolean }>({
    mutationFn: ({ id, active }) =>
      active ? adminClient.webhookEndpoints.enable(id) : adminClient.webhookEndpoints.disable(id),
    invalidate: [['webhook-endpoints'], [STOREFRONT_WEBHOOK_QUERY_RESOURCE]],
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_update'),
    onSuccess: (_data, { id }) => {
      // Detail page reads `disabled_at` + `active` directly from the
      // single-endpoint cache; invalidating only the list misses it.
      queryClient.invalidateQueries({ queryKey: buildKey('webhook-endpoints', id) })
    },
  })
}

export function useSendTestWebhook() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<WebhookDelivery, Error, string>({
    mutationFn: (id) => adminClient.webhookEndpoints.sendTest(id),
    successMessage: false,
    errorMessage: i18n.t('admin.settings.webhooks.errors.send_test_failed'),
    onSuccess: (_data, endpointId) => {
      // Refetch the deliveries list embedded in the detail page (the new test
      // row needs to appear without a manual refresh) and the endpoint's
      // detail cache (total/successful/failed counts + last_delivery_at).
      queryClient.invalidateQueries({ queryKey: buildKey('webhook-deliveries', endpointId) })
      queryClient.invalidateQueries({ queryKey: buildKey('webhook-endpoints', endpointId) })
    },
  })
}

// Refetches before `untilDelivered` gives up on a delivery Spree never sends
// (no job worker running, or one retried for a long time).
const DELIVERY_POLL_LIMIT = 60

function isAwaitingDelivery(state: {
  data?: { delivered_at?: string | null }
  error: unknown
  dataUpdateCount: number
}) {
  return !state.data?.delivered_at && !state.error && state.dataUpdateCount < DELIVERY_POLL_LIMIT
}

/**
 * One delivery. With `untilDelivered`, it is refetched every second until
 * Spree has sent it, so a test delivery's response shows as soon as it lands.
 * `awaitingDelivery` is true while it is still refetched.
 */
export function useWebhookDelivery(
  endpointId: string | undefined,
  deliveryId: string | undefined,
  { untilDelivered = false }: { untilDelivered?: boolean } = {},
) {
  const queryClient = useQueryClient()
  const queryKey = useResourceKey(
    'webhook-endpoints',
    endpointId ?? 'noop',
    'deliveries',
    deliveryId ?? 'noop',
  )
  const query = useQuery({
    queryKey,
    queryFn: () =>
      adminClient.webhookEndpoints.deliveries.get(endpointId as string, deliveryId as string),
    enabled: !!endpointId && !!deliveryId,
    refetchInterval: (query) => (untilDelivered && isAwaitingDelivery(query.state) ? 1000 : false),
  })
  const state = queryClient.getQueryState<WebhookDelivery>(queryKey)
  const awaitingDelivery = untilDelivered && !!deliveryId && !!state && isAwaitingDelivery(state)

  return { ...query, awaitingDelivery }
}

export function useRedeliverWebhookDelivery(endpointId: string) {
  return useResourceMutation<WebhookDelivery, Error, string>({
    mutationFn: (deliveryId) =>
      adminClient.webhookEndpoints.deliveries.redeliver(endpointId, deliveryId),
    invalidate: [
      // The deliveries table queried via ResourceTable + the endpoint's
      // detail cache (totals + last_delivery_at).
      ['webhook-deliveries', endpointId],
      ['webhook-endpoints', endpointId],
    ],
    successMessage: false,
    errorMessage: i18n.t('admin.settings.webhooks.errors.redeliver_failed'),
  })
}
