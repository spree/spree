import type { StoreUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  STORE_QUERY_RESOURCE,
  useResourceKey,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'
import { TRANSLATIONS_QUERY_RESOURCE } from './use-translations'

// Reads the same cache entry `<StoreProvider>` maintains — settings pages and
// the provider (nav badge, pickers, Getting Started) always agree.
export function useStoreSettings() {
  return useQuery({
    queryKey: useResourceKey(STORE_QUERY_RESOURCE),
    queryFn: () => adminClient.store.get(),
  })
}

/**
 * The pricing and inventory engines this store can choose between. Static for
 * the life of a deploy — the list changes only when a connector gem is
 * installed or an integration is connected — so it is cached generously.
 */
export function useStoreDataSources() {
  return useQuery({
    queryKey: useResourceKey(STORE_QUERY_RESOURCE, 'data-sources'),
    queryFn: () => adminClient.store.dataSources(),
    staleTime: 5 * 60 * 1000,
  })
}

/**
 * How this marketplace can pay its sellers.
 *
 * Its own query rather than part of the data sources: a payout provider is
 * not a source of catalog data, and choosing one changes what sellers must
 * do before they can be paid.
 */
export function usePayoutProviders() {
  return useQuery({
    queryKey: useResourceKey(STORE_QUERY_RESOURCE, 'payout-providers'),
    queryFn: () => adminClient.payoutProviders.list(),
    staleTime: 5 * 60 * 1000,
  })
}

export function useUpdateStoreSettings() {
  return useResourceMutation<unknown, Error, StoreUpdateParams>({
    mutationFn: (params) => adminClient.store.update(params),
    // Seller balances carry the payout provider the settle prompt describes.
    invalidate: [[STORE_QUERY_RESOURCE], [TRANSLATIONS_QUERY_RESOURCE, 'store'], ['sellers']],
    successMessage: false,
    errorMessage: false,
  })
}
