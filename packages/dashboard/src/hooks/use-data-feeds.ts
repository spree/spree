import type {
  DataFeed,
  DataFeedCreateParams,
  DataFeedType,
  DataFeedUpdateParams,
} from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'
import i18n from 'i18next'
import { type DataFeedRun, isRunPending } from '../lib/data-feed-files'

const RUN_POLL_INTERVAL = 2000

/** The feed types the server registers, extensions' included. Fixed per server boot. */
export function useDataFeedTypes() {
  return useQuery({
    queryKey: useResourceKey('data-feed-types'),
    queryFn: () => adminClient.dataFeeds.types(),
    staleTime: 30 * 60 * 1000,
  })
}

/** Every feed of the store with its files, refetched while one has files never written. */
export function useDataFeeds() {
  return useQuery({
    queryKey: useResourceKey('data-feeds'),
    // A store has one feed of each type, so a page holds them all.
    queryFn: () => adminClient.dataFeeds.list({ expand: ['files'], limit: 100 }),
    // A run changes the files in the background, so a cached answer is never fresh.
    staleTime: 0,
    refetchInterval: ({ state }) =>
      state.data?.data.some(({ active, files }) => active && isRunPending(files, { after: null }))
        ? RUN_POLL_INTERVAL
        : false,
  })
}

/** One feed with its files, refetched while `run` has files left to write. */
export function useDataFeed(id: string, run: DataFeedRun | null) {
  return useQuery({
    queryKey: useResourceKey('data-feeds', id),
    queryFn: () => adminClient.dataFeeds.get(id, { expand: ['files'] }),
    refetchInterval: ({ state }) =>
      run && state.data?.active && isRunPending(state.data.files, run) ? RUN_POLL_INTERVAL : false,
  })
}

/**
 * Creates the feed of a type, at an address that ends with the type's name. When
 * another feed has that address, the server picks a random one.
 */
export function useEnableDataFeed() {
  return useResourceMutation<DataFeed, Error, DataFeedType & { slugTaken: boolean }>({
    mutationFn: ({ type, label, slugTaken }) =>
      adminClient.dataFeeds.create({
        type,
        name: label,
        ...(slugTaken ? {} : { slug: type }),
      } satisfies DataFeedCreateParams),
    invalidate: [['data-feeds']],
    successMessage: i18n.t('admin.data_feeds.messages.enabled'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
    showValidationErrors: true,
  })
}

export function useUpdateDataFeed(id: string) {
  return useResourceMutation<DataFeed, Error, DataFeedUpdateParams>({
    mutationFn: (params) => adminClient.dataFeeds.update(id, params),
    invalidate: [['data-feeds'], ['data-feeds', id]],
    successMessage: i18n.t('admin.data_feeds.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useRegenerateDataFeed() {
  return useResourceMutation<DataFeed, Error, string>({
    mutationFn: (id) => adminClient.dataFeeds.regenerate(id),
    invalidate: [['data-feeds']],
    successMessage: i18n.t('admin.data_feeds.messages.regenerating'),
    errorMessage: i18n.t('admin.data_feeds.messages.regenerate_failed'),
  })
}
