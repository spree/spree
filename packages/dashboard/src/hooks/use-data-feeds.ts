import type { DataFeed, DataFeedCreateParams, DataFeedUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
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

/** One feed with its files, refetched while `run` has files left to write. */
export function useDataFeed(id: string, run: DataFeedRun | null) {
  return useQuery({
    queryKey: useResourceKey('data-feeds', id),
    queryFn: () => adminClient.dataFeeds.get(id, { expand: ['files'] }),
    refetchInterval: ({ state }) =>
      run && state.data?.active && isRunPending(state.data.files, run) ? RUN_POLL_INTERVAL : false,
  })
}

export function useCreateDataFeed() {
  return useResourceMutation<DataFeed, Error, DataFeedCreateParams>({
    mutationFn: (params) => adminClient.dataFeeds.create(params),
    invalidate: [['data-feeds']],
    successMessage: i18n.t('admin.data_feeds.messages.created'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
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

export function useDeleteDataFeed() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.dataFeeds.delete(id),
    invalidate: [['data-feeds']],
    successMessage: i18n.t('admin.data_feeds.messages.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('data-feeds', id) })
    },
  })
}
