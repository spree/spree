import type { Storefront, StorefrontUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  STORE_QUERY_RESOURCE,
  Subject,
  usePermissions,
  useResourceKey,
  useResourceMutation,
  useStore,
} from '@spree/dashboard-core'
import { toastManager } from '@spree/dashboard-ui'
import { type QueryClient, type QueryKey, useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'

/** The store's storefront: its URL and how storefront sync is doing. */
export function useStorefront() {
  return useQuery({
    queryKey: useResourceKey('storefront'),
    queryFn: () => adminClient.storefront.get(),
    // Its status follows the storefront's answers and the webhooks pages.
    staleTime: 0,
    // Spree stops waiting for the storefront's answer after a minute.
    refetchInterval: (query) => (query.state.data?.status === 'checking' ? 1000 : false),
  })
}

/** The sync key this browser session was shown, and its id. */
interface StorefrontSessionKey {
  id: string | null
  value: string
}

/**
 * The sync key this browser session was shown, while it is still the
 * storefront's. Spree answers with it only once, so it outlives the sheet or
 * page that asked for it.
 */
export function useStorefrontKey(storefront: Storefront | undefined) {
  const { data } = useQuery<StorefrontSessionKey | null>({
    queryKey: useResourceKey('storefront-key'),
    queryFn: () => null,
    staleTime: Number.POSITIVE_INFINITY,
    gcTime: Number.POSITIVE_INFINITY,
  })
  return data && data.id === storefront?.key_id ? data.value : null
}

/**
 * Whether the signed-in person may turn storefront sync on and check it. Only
 * the first time does that create a webhook endpoint.
 */
export function useCanSyncStorefront() {
  const { permissions } = usePermissions()
  const { data: storefront } = useStorefront()
  const hasEndpoint = !!storefront?.key_id
  return (
    permissions.can('update', Subject.Store) &&
    permissions.can(hasEndpoint ? 'update' : 'create', Subject.WebhookEndpoint)
  )
}

/**
 * Sends a change to the storefront and caches what it answered. Signing out
 * clears the cache, so an answer that arrives afterwards is dropped: the key
 * in it must not reach the next person to sign in.
 */
export async function cacheStorefrontAnswer(
  queryClient: QueryClient,
  { queryKey, keyKey }: { queryKey: QueryKey; keyKey: QueryKey },
  request: () => Promise<Storefront>,
) {
  const cache = queryClient.getQueryCache()
  const sessionKey = cache.build(
    queryClient,
    queryClient.defaultQueryOptions({ queryKey: keyKey, gcTime: Number.POSITIVE_INFINITY }),
  )
  const signedOut = () => cache.get(sessionKey.queryHash) !== sessionKey
  const updates = () => queryClient.getQueryState(queryKey)?.dataUpdateCount ?? 0
  const updatesBefore = updates()

  const storefront = await request()
  if (signedOut()) return storefront

  // Another answer arrived meanwhile and may be the newer one, so ask again.
  // An answer with a key is always shown: the key comes only once.
  if (!storefront.secret_key && updates() !== updatesBefore) {
    await queryClient.invalidateQueries({ queryKey })
    return storefront
  }

  // An older read still running would overwrite this answer.
  await queryClient.cancelQueries({ queryKey })
  if (signedOut()) return storefront

  queryClient.setQueryData(queryKey, storefront)
  if (storefront.secret_key) {
    queryClient.setQueryData<StorefrontSessionKey>(keyKey, {
      id: storefront.key_id,
      value: storefront.secret_key,
    })
  }
  return storefront
}

/**
 * Runs inside the mutation and pins the store it started in, so switching
 * stores meanwhile can't change or show another one's.
 */
function useStorefrontRequest() {
  const { storeId } = useStore()
  const queryClient = useQueryClient()
  const queryKey = useResourceKey('storefront')
  const keyKey = useResourceKey('storefront-key')
  return (request: (options: { headers: Record<string, string> }) => Promise<Storefront>) =>
    cacheStorefrontAnswer(queryClient, { queryKey, keyKey }, () =>
      request({ headers: { 'X-Spree-Store-Id': storeId } }),
    )
}

/**
 * Saves the storefront URL, which also completes the `setup_storefront` task,
 * and turns storefront sync on. Without a URL, turns on, updates or resumes sync
 * at the saved one, which someone may have changed since this page read it.
 */
export function useUpdateStorefront() {
  const request = useStorefrontRequest()
  const canSync = useCanSyncStorefront()
  return useResourceMutation<Storefront, Error, string | undefined>({
    mutationFn: (storefrontUrl) =>
      request((options) =>
        adminClient.storefront.update(
          storefrontUrl === undefined ? {} : { storefront_url: storefrontUrl },
          options,
        ),
      ),
    invalidate: [
      [STORE_QUERY_RESOURCE],
      ['allowed-origins'],
      ['agentic-shopping'],
      ['webhook-endpoints'],
    ],
    successMessage: false,
    errorMessage: false,
    // Spree says which address or permission is the problem.
    onError: (error) => toastManager.add({ type: 'error', title: error.message }),
    onSuccess: ({ sync_error }) => {
      if (!sync_error || !canSync) return
      toastManager.add({
        type: 'error',
        title: i18n.t('admin.pages.settings.storefront.sync.errors.turn_on_failed'),
        description: sync_error,
      })
    },
  })
}

/** Saves the settings the storefront follows. Without a URL, sync stays as it is. */
export function useUpdateStorefrontSettings() {
  const request = useStorefrontRequest()
  return useResourceMutation<Storefront, Error, Omit<StorefrontUpdateParams, 'storefront_url'>>({
    mutationFn: (settings) =>
      request((options) => adminClient.storefront.update(settings, options)),
    invalidate: [[STORE_QUERY_RESOURCE]],
    successMessage: false,
    errorMessage: false,
  })
}

/** Sends a test event, whose answer the status then shows. */
export function useCheckStorefront() {
  const request = useStorefrontRequest()
  return useResourceMutation<Storefront>({
    mutationFn: () => request((options) => adminClient.storefront.check(options)),
    successMessage: false,
    errorMessage: i18n.t('admin.pages.settings.storefront.sync.errors.check_failed'),
  })
}

/** Gives storefront sync a new key, for when the storefront never got the old one. */
export function useRenewStorefrontKey() {
  const request = useStorefrontRequest()
  return useResourceMutation<Storefront, Error, string>({
    mutationFn: (keyId) =>
      request((options) => adminClient.storefront.renewKey({ key_id: keyId }, options)),
    // Also after a refusal: someone else may have renewed the key.
    invalidate: [['storefront'], ['webhook-endpoints']],
    successMessage: false,
    errorMessage: i18n.t('admin.pages.settings.storefront.sync.errors.new_key_failed'),
  })
}
