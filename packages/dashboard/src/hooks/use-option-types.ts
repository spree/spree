import type {
  OptionType,
  OptionTypeCreateParams,
  OptionTypeUpdateParams,
  OptionValue,
} from '@spree/admin-sdk'
import {
  adminClient,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import { TRANSLATIONS_QUERY_RESOURCE, useInvalidateTranslations } from './use-translations'

/** Human-readable label for an option value, including its option type. */
export function optionValueLabel(optionValue: OptionValue): string {
  const typeLabel = optionValue.option_type_label ?? optionValue.option_type_name
  const valueLabel = optionValue.label ?? optionValue.name
  return typeLabel ? `${typeLabel}: ${valueLabel}` : valueLabel
}

/** Client-side filter for option-value pickers backed by a preloaded catalog. */
export function filterOptionValues(optionValues: OptionValue[], query: string): OptionValue[] {
  const normalized = query.trim().toLowerCase()
  if (!normalized) return optionValues
  return optionValues.filter((optionValue) =>
    optionValueLabel(optionValue).toLowerCase().includes(normalized),
  )
}

interface UseOptionTypesParams {
  page?: number
  limit?: number
}

/**
 * Prop bundle for a `<ResourceMultiAutocomplete>` over option types. Pass a
 * unique `queryKey` per instance so independent caches don't collide.
 */
export function optionTypeAutocompleteProps(queryKey: string) {
  return {
    queryKey,
    search: (q: string) =>
      adminClient.optionTypes.list({
        search: q,
        limit: 100,
        sort: 'name',
        fields: ['name', 'label'],
      }),
    hydrate: (ids: string[]) => adminClient.optionTypes.list({ id_in: ids, limit: ids.length }),
    getOptionLabel: (optionType: OptionType) =>
      optionType.label ?? optionType.name ?? optionType.id,
    placeholder: i18n.t('admin.product_types.option_type_search_placeholder'),
    emptyText: i18n.t('admin.product_types.no_option_types'),
  }
}

export function useOptionTypes({ page = 1, limit = 100 }: UseOptionTypesParams = {}) {
  return useQuery({
    queryKey: useResourceKey('option-types', { page, limit }),
    queryFn: () =>
      adminClient.optionTypes.list({
        page,
        limit,
        expand: ['option_values'],
      }),
    staleTime: 1000 * 60 * 5,
  })
}

/**
 * Resolves a specific set of option type ids, regardless of where they fall in
 * the global list — a product type can reference option types past the first
 * page, which a plain `useOptionTypes()` would silently omit.
 */
export function useOptionTypesByIds(ids: string[] | undefined) {
  const idList = ids ?? []
  return useQuery({
    queryKey: useResourceKey('option-types', 'by-ids', idList),
    // Expands option_values, unlike the autocomplete's `hydrate`: callers here
    // feed the values picker, which reads `option_type.option_values`.
    queryFn: () =>
      adminClient.optionTypes.list({
        id_in: idList,
        limit: idList.length,
        expand: ['option_values'],
      }),
    enabled: idList.length > 0,
    staleTime: 1000 * 60 * 5,
  })
}

export function useOptionType(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('option-types', id ?? 'noop'),
    queryFn: () => fetchOptionType(id as string),
    enabled: !!id,
  })
}

/**
 * An option type with its values, and with `withSellers` the seller who
 * added each.
 */
export function fetchOptionType(id: string, { withSellers = true } = {}) {
  return adminClient.optionTypes.get(id, {
    expand: withSellers ? ['option_values', 'option_values.added_by_seller'] : ['option_values'],
  })
}

export function useCreateOptionType() {
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<OptionType, Error, OptionTypeCreateParams>({
    mutationFn: (params) => adminClient.optionTypes.create(params),
    invalidate: [['option-types'], [TRANSLATIONS_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.option_types.messages.created'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
    onSuccess: () => invalidateTranslations(),
  })
}

export function useUpdateOptionType(id: string) {
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<OptionType, Error, OptionTypeUpdateParams>({
    mutationFn: (params) => adminClient.optionTypes.update(id, params),
    invalidate: [['option-types'], ['option-types', id], [TRANSLATIONS_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.option_types.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
    onSuccess: () => invalidateTranslations(),
  })
}

export function useDeleteOptionType() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.optionTypes.delete(id),
    invalidate: [['option-types'], [TRANSLATIONS_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.option_types.messages.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('option-types', id) })
      invalidateTranslations()
    },
  })
}
