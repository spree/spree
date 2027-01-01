import type { Policy, PolicyCreateParams, PolicyUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  listEveryPage,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'

/** Every policy in the store, across all pages. */
export function usePolicies({ enabled = true }: { enabled?: boolean } = {}) {
  return useQuery({
    queryKey: useResourceKey('policies', { all: true }),
    queryFn: () => listEveryPage((page) => adminClient.policies.list({ page, limit: 100 })),
    enabled,
  })
}

export function usePolicy(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('policies', id ?? 'noop'),
    queryFn: () => adminClient.policies.get(id as string),
    enabled: !!id,
  })
}

export function useCreatePolicy() {
  return useResourceMutation<Policy, Error, PolicyCreateParams>({
    mutationFn: (params) => adminClient.policies.create(params),
    invalidate: [['policies'], ['agentic-shopping']],
    successMessage: i18n.t('admin.policies.messages.created'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

export function useUpdatePolicy(id: string) {
  return useResourceMutation<Policy, Error, PolicyUpdateParams>({
    mutationFn: (params) => adminClient.policies.update(id, params),
    invalidate: [['policies'], ['policies', id], ['agentic-shopping']],
    successMessage: i18n.t('admin.policies.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useDeletePolicy() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.policies.delete(id),
    invalidate: [['policies'], ['agentic-shopping']],
    successMessage: i18n.t('admin.policies.messages.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('policies', id) })
    },
  })
}
