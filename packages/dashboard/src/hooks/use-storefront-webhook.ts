import type { StorefrontWebhook } from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'
import i18n from 'i18next'

export const STOREFRONT_WEBHOOK_QUERY_RESOURCE = 'storefront-webhook'

/** Whether the storefront receives webhooks, and the endpoint that delivers them. */
export function useStorefrontWebhook({ enabled = true }: { enabled?: boolean } = {}) {
  return useQuery({
    queryKey: useResourceKey(STOREFRONT_WEBHOOK_QUERY_RESOURCE),
    queryFn: () => adminClient.store.storefrontWebhook.get(),
    enabled,
  })
}

/** Creates the storefront's endpoint. The response carries its secret once. */
export function useConnectStorefrontWebhook() {
  return useResourceMutation<StorefrontWebhook, Error, void>({
    mutationFn: () => adminClient.store.storefrontWebhook.create(),
    invalidate: [[STOREFRONT_WEBHOOK_QUERY_RESOURCE], ['webhook-endpoints']],
    // The secret dialog follows instead of a toast.
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

/** Points the endpoint at an old storefront URL to the current one. */
export function useRepointStorefrontWebhook() {
  return useResourceMutation<StorefrontWebhook, Error, void>({
    mutationFn: () => adminClient.store.storefrontWebhook.update(),
    invalidate: [[STOREFRONT_WEBHOOK_QUERY_RESOURCE], ['webhook-endpoints']],
    successMessage: i18n.t('admin.settings.webhooks.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}
