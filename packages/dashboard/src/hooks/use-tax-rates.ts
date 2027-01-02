import type { TaxRate, TaxRateCreateParams, TaxRateUpdateParams } from '@spree/admin-sdk'
import {
  adminClient,
  STORE_QUERY_RESOURCE,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'

export function useTaxRates({ page = 1, limit = 100 }: { page?: number; limit?: number } = {}) {
  return useQuery({
    queryKey: useResourceKey('tax-rates', { page, limit }),
    queryFn: () => adminClient.taxRates.list({ page, limit, sort: 'name' }),
    staleTime: 1000 * 60 * 5,
  })
}

export function useTaxRate(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('tax-rates', id ?? 'noop'),
    queryFn: () => adminClient.taxRates.get(id as string),
    enabled: !!id,
  })
}

export function useCreateTaxRate() {
  return useResourceMutation<TaxRate, Error, TaxRateCreateParams>({
    mutationFn: (params) => adminClient.taxRates.create(params),
    // STORE_QUERY_RESOURCE refreshes the setup-task state (Getting Started + nav badge).
    invalidate: [['tax-rates'], [STORE_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.tax_rates.messages.created'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
  })
}

export function useUpdateTaxRate(id: string) {
  return useResourceMutation<TaxRate, Error, TaxRateUpdateParams>({
    mutationFn: (params) => adminClient.taxRates.update(id, params),
    invalidate: [['tax-rates'], ['tax-rates', id]],
    successMessage: i18n.t('admin.tax_rates.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useDeleteTaxRate() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.taxRates.delete(id),
    invalidate: [['tax-rates'], [STORE_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.tax_rates.messages.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('tax-rates', id) })
    },
  })
}

/**
 * The tax engines this installation can use, each declaring what it cannot
 * handle. The engines are registered in code, but each one's setup issues come
 * from the store's own records, such as its stock locations, so a form that
 * shows them passes `fresh` to read them again whenever it opens.
 */
export function useTaxProviders({ fresh = false }: { fresh?: boolean } = {}) {
  return useQuery({
    queryKey: useResourceKey('tax-providers'),
    queryFn: () => adminClient.taxProviders.list(),
    staleTime: Number.POSITIVE_INFINITY,
    refetchOnMount: fresh ? 'always' : true,
  })
}

/** Shorter queries match too much of a catalogue; the API answers them empty. */
const TAX_CODE_SEARCH_MIN_LENGTH = 2

/** Searches the tax codes of every engine named, in one list. */
export function useTaxCodeSearch(providerIds: string[], query: string) {
  return useQuery({
    queryKey: useResourceKey('tax-codes', providerIds, query),
    queryFn: async () => {
      // One engine being down must not hide the codes the others found.
      const answers = await Promise.allSettled(
        providerIds.map((id) => adminClient.taxProviders.taxCodes(id, { q: query })),
      )
      const found = answers.flatMap((answer) =>
        answer.status === 'fulfilled' ? answer.value.data : [],
      )
      const failure = answers.find((answer) => answer.status === 'rejected')
      if (found.length === 0 && failure) throw failure.reason
      return found
    },
    enabled: providerIds.length > 0 && query.length >= TAX_CODE_SEARCH_MIN_LENGTH,
    staleTime: 5 * 60 * 1000,
  })
}
