import type {
  BusinessEntity,
  BusinessEntityCreateParams,
  BusinessEntityUpdateParams,
} from '@spree/admin-sdk'
import {
  adminClient,
  STORE_CONFIG_STALE_TIME,
  useResourceKey,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery } from '@tanstack/react-query'
import i18n from 'i18next'

/** Every business entity of the store, for the market form's picker. */
export function useBusinessEntities() {
  return useQuery({
    queryKey: useResourceKey('business-entities', 'all'),
    queryFn: () => adminClient.businessEntities.list({ limit: 100 }),
    staleTime: STORE_CONFIG_STALE_TIME,
  })
}

export function useBusinessEntity(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('business-entities', id ?? 'noop'),
    queryFn: () => adminClient.businessEntities.get(id as string),
    enabled: !!id,
  })
}

export function useCreateBusinessEntity() {
  return useResourceMutation<BusinessEntity, Error, BusinessEntityCreateParams>({
    mutationFn: (params) => adminClient.businessEntities.create(params),
    invalidate: [['business-entities']],
    successMessage: i18n.t('admin.business_entities.messages.created'),
    errorMessage: i18n.t('admin.business_entities.errors.failed_to_create'),
  })
}

export function useUpdateBusinessEntity(id: string) {
  return useResourceMutation<BusinessEntity, Error, BusinessEntityUpdateParams>({
    mutationFn: (params) => adminClient.businessEntities.update(id, params),
    invalidate: [['business-entities']],
    successMessage: i18n.t('admin.business_entities.messages.updated'),
    errorMessage: i18n.t('admin.business_entities.errors.failed_to_update'),
  })
}

export function useDeleteBusinessEntity() {
  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.businessEntities.delete(id),
    // Its markets go back to the default entity.
    invalidate: [['business-entities'], ['markets']],
    successMessage: i18n.t('admin.business_entities.messages.deleted'),
    errorMessage: i18n.t('admin.business_entities.errors.failed_to_delete'),
    // The list has no form to say why: an entity that has issued invoices is kept.
    showValidationErrors: true,
  })
}
