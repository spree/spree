import type {
  Integration,
  IntegrationCreateParams,
  IntegrationUpdateParams,
} from '@spree/admin-sdk'
import {
  adminClient,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import { useCallback } from 'react'

/** Integrations connected to the current store, with secrets masked. */
export function useIntegrations() {
  return useQuery({
    queryKey: useResourceKey('integrations'),
    queryFn: () => adminClient.integrations.list({ limit: 100 }),
  })
}

/** Registered integration types and their configuration schemas — static registry discovery, cached long. */
export function useIntegrationTypes() {
  return useQuery({
    queryKey: useResourceKey('integrations', 'types'),
    queryFn: () => adminClient.integrations.types(),
    staleTime: 1000 * 60 * 30,
  })
}

/**
 * Connects an integration type to the store. Activating verifies the
 * connection server-side.
 *
 * Provider discovery is invalidated alongside: a carrier's rate and
 * fulfillment providers only become selectable once its integration is
 * connected, and those lists cache for half an hour.
 */
export function useCreateIntegration() {
  return useResourceMutation<Integration, Error, IntegrationCreateParams>({
    mutationFn: (params) => adminClient.integrations.create(params),
    invalidate: [['integrations'], ['delivery-methods']],
    successMessage: i18n.t('admin.integrations.messages.connected'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

/**
 * Updates credentials or activation. Masked secrets round-trip safely.
 * `showValidationErrors` toasts a failed activation for callers with no form
 * to show it in, such as the gallery card's switch.
 */
export function useUpdateIntegration(
  id: string,
  { showValidationErrors = false }: { showValidationErrors?: boolean } = {},
) {
  const queryClient = useQueryClient()
  const resourceKey = useResourceKeyBuilder()
  return useResourceMutation<Integration, Error, IntegrationUpdateParams>({
    showValidationErrors,
    mutationFn: (params) => adminClient.integrations.update(id, params),
    invalidate: [['integrations'], ['delivery-methods']],
    // A refused activation still records its connection check in the call log.
    onError: () => queryClient.invalidateQueries({ queryKey: resourceKey('integrations', id) }),
    successMessage: i18n.t('admin.integrations.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

/** Disconnects an integration, deleting its stored credentials. */
export function useDeleteIntegration() {
  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.integrations.delete(id),
    invalidate: [['integrations'], ['delivery-methods']],
    successMessage: i18n.t('admin.integrations.messages.disconnected'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
  })
}

/** One integration, with its call log counts. */
export function useIntegration(id: string) {
  return useQuery({
    queryKey: useResourceKey('integrations', id),
    queryFn: () => adminClient.integrations.get(id),
  })
}

// Plain mutation: the result is displayed inline in the sheet, not toasted —
// a failed check is expected output, not an error condition.
export function useTestIntegration() {
  const queryClient = useQueryClient()
  const resourceKey = useResourceKeyBuilder()
  return useMutation({
    mutationFn: (id: string) => adminClient.integrations.test(id),
    // The check's own calls land in the call log and its counts.
    onSettled: (_data, _error, id) =>
      queryClient.invalidateQueries({ queryKey: resourceKey('integrations', id) }),
  })
}

/** The integration's most recent calls, for the preview in its sheet. */
export function useRecentIntegrationLogs(id: string) {
  return useQuery({
    queryKey: useResourceKey('integrations', id, 'logs', 'recent'),
    queryFn: () => adminClient.integrations.logs.list(id, { limit: RECENT_LOG_COUNT }),
  })
}

/** The call log page's list request, for its table to page, sort and filter. */
export function useIntegrationLogsFetcher(id: string) {
  return useCallback(
    (params: Parameters<typeof adminClient.integrations.logs.list>[1]) =>
      adminClient.integrations.logs.list(id, params),
    [id],
  )
}

/** One recorded call, with its request and response. */
export function useIntegrationLog(id: string, logId: string) {
  return useQuery({
    queryKey: useResourceKey('integrations', id, 'logs', logId),
    queryFn: () => adminClient.integrations.logs.get(id, logId),
  })
}

const RECENT_LOG_COUNT = 5
