import type { OptionTypeKind } from '@spree/core'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useCallback } from 'react'
import type {
  PanelCollection,
  PanelDeliveryProfile,
  PanelNamedRecord,
  PanelOptionType,
  PanelOptionValue,
  PanelPackageType,
  PanelProductType,
} from '../api-client'
import { getApiClient } from '../api-client'
import { Subject } from '../lib/permissions'
import { useResourceKey } from '../lib/query-keys'
import { usePermissions } from '../providers/permission-provider'

/**
 * The reference data the product form's pickers read.
 *
 * Deliberately separate from the operator dashboard's own `useOptionTypes`
 * and friends, which back its management pages and carry the full CRUD each
 * resource needs. These read through the registered panel client, so the same
 * cards work in a seller's panel against the Seller API — and answer empty
 * when a panel registers no such resource, which is how a card knows to hide.
 *
 * Keys go through `useResourceKey`, so they carry the tenant — the store on the
 * operator's panel, the seller on a seller's. Flat keys would serve one
 * tenant's categories to the next within the stale window, and a save from that
 * form would write ids belonging to somebody else.
 *
 * They are also keyed UNDER the resource they mirror — `['package-types',
 * tenant, 'panel-form', ...]`, not `['panel-form-package-types', tenant]` — so
 * that the `invalidate: [['package-types']]` a management page already declares
 * sweeps them by prefix. Keyed to one side, a carton created in settings stayed
 * invisible to this form for the whole stale window below, and the section that
 * only renders once a carton exists went on claiming there were none.
 */

const FIVE_MINUTES = 1000 * 60 * 5

export function useFormOptionTypes(enabled = true) {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('option-types', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelOptionType[] }> =>
      (await client.optionTypes?.list({ limit: 100 })) ?? { data: [] },
    enabled: enabled && Boolean(client.optionTypes),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormMarkets(enabled = true) {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('markets', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelNamedRecord[] }> =>
      (await client.markets?.list({ limit: 100 })) ?? { data: [] },
    enabled: enabled && Boolean(client.markets),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormCategories(enabled = true) {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('categories', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelNamedRecord[] }> =>
      (await client.categories?.list({ limit: 100 })) ?? { data: [] },
    enabled: enabled && Boolean(client.categories),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormCollections(enabled = true) {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('collections', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelCollection[] }> =>
      (await client.collections?.list({ limit: 100 })) ?? { data: [] },
    enabled: enabled && Boolean(client.collections),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormProductTypes(enabled = true) {
  const client = getApiClient()
  const { permissions } = usePermissions()

  return useQuery({
    queryKey: useResourceKey('product-types', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelProductType[] }> =>
      (await client.productTypes?.list({ limit: 100 })) ?? { data: [] },
    enabled:
      enabled && Boolean(client.productTypes) && permissions.can('read', Subject.ProductType),
    staleTime: FIVE_MINUTES,
  })
}

/** One product type, for the option types and custom fields it seeds. */
export function useFormProductType(id?: string) {
  const client = getApiClient()
  const { permissions } = usePermissions()

  return useQuery({
    queryKey: useResourceKey('product-types', 'panel-form', id),
    queryFn: () => client.productTypes?.get(id as string) as Promise<PanelProductType>,
    enabled:
      Boolean(id) && Boolean(client.productTypes) && permissions.can('read', Subject.ProductType),
    staleTime: FIVE_MINUTES,
  })
}

/**
 * Fetches the option types a product type names, by id, through the
 * registered client. Both the Admin and the Seller option-types endpoints
 * filter on `id_in`, so this works in either panel.
 */
export async function fetchOptionTypesByIds(ids: string[]): Promise<{ data: PanelOptionType[] }> {
  const client = getApiClient()
  if (!client.optionTypes || ids.length === 0) return { data: [] }

  return client.optionTypes.list({ id_in: ids, limit: ids.length })
}

/**
 * Option types named by a product type, fetched by id rather than picked out
 * of the form's list: that list is one page, so a type naming an option type
 * past it would otherwise offer nothing.
 */
export function useFormOptionTypesByIds(ids?: string[]) {
  const client = getApiClient()
  const wanted = ids ?? []

  return useQuery({
    queryKey: useResourceKey('option-types', 'panel-form', 'by-ids', wanted),
    queryFn: () => fetchOptionTypesByIds(wanted),
    enabled: wanted.length > 0 && Boolean(client.optionTypes),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormTaxCategories() {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('tax-categories', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelNamedRecord[] }> =>
      (await client.taxCategories?.list({ limit: 100 })) ?? { data: [] },
    enabled: Boolean(client.taxCategories),
    staleTime: FIVE_MINUTES,
  })
}

export function useFormDeliveryProfiles() {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('delivery-profiles', 'panel-form'),
    queryFn: async (): Promise<{ data: PanelDeliveryProfile[] }> =>
      (await client.deliveryProfiles?.list({ limit: 100 })) ?? { data: [] },
    enabled: Boolean(client.deliveryProfiles),
    staleTime: FIVE_MINUTES,
  })
}

/**
 * Carton package types, plus whether this panel manages them at all.
 *
 * `supported` is what separates "this panel has no such page" (a seller's,
 * where the packing card should not appear) from "the store has not created a
 * carton yet" (an operator's, where it appears disabled and says where to go).
 */
export function useFormCartonPackageTypes() {
  const client = getApiClient()
  const { permissions } = usePermissions()
  // A member who may not read packaging is treated like a panel without it:
  // the packing card stays hidden rather than loading a list that is refused.
  const supported = Boolean(client.packageTypes) && permissions.can('read', Subject.PackageType)

  const query = useQuery({
    queryKey: useResourceKey('package-types', 'panel-form', 'cartons'),
    queryFn: async (): Promise<{ data: PanelPackageType[] }> =>
      (await client.packageTypes?.list({ limit: 100, kind_eq: 'carton' })) ?? { data: [] },
    enabled: supported,
    staleTime: FIVE_MINUTES,
    // The seller endpoint returns their own cartons before the
    // marketplace's, so the 100-row ceiling cuts the shared vocabulary rather
    // than the seller's own measurements. Ordered there rather than here
    // because the page is taken before anything client-side could reorder it.
  })

  return { ...query, supported }
}

/**
 * Deletes the media a product form marked for removal, after the product
 * itself saved. Resolves to how many deletes failed, so the form can say so.
 */
export function useCommitRemovedProductMedia(productId: string) {
  const client = getApiClient()
  const queryClient = useQueryClient()
  const mediaKey = useResourceKey('products', productId, 'media')

  return useCallback(
    async (mediaIds: string[] | undefined) => {
      // Independent deletes, so all at once: a bulk removal of twenty files
      // waits on one round trip rather than twenty.
      const results = await Promise.allSettled(
        (mediaIds ?? []).map((mediaId) => client.deleteProductMedia?.(productId, mediaId)),
      )
      const failed = results.filter((result) => result.status === 'rejected').length
      if (mediaIds?.length) await queryClient.invalidateQueries({ queryKey: mediaKey })
      return failed
    },
    [client, productId, queryClient, mediaKey],
  )
}

/**
 * Removing a file already on the product, straight away.
 *
 * @deprecated The product form now removes files on save — mark them in
 * `removed_media_ids` and commit with `useCommitRemovedProductMedia`. Kept
 * until the next minor release.
 */
export function useFormDeleteProductMedia(productId: string) {
  const client = getApiClient()
  const queryClient = useQueryClient()
  // Resolved here rather than in the callback: it is a hook. No `panel-form`
  // segment on this one — it must match the key the gallery reads, which is
  // the operator dashboard's own `useProductMedia`.
  const mediaKey = useResourceKey('products', productId, 'media')

  return useMutation({
    mutationFn: async (mediaId: string) => {
      await client.deleteProductMedia?.(productId, mediaId)
    },
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: mediaKey })
    },
  })
}

/**
 * Option types a product's variants use, fetched by name: the form's list is
 * one page, so a product using a type past it would otherwise lose its row.
 */
export function useFormOptionTypesByNames(names: string[]) {
  const client = getApiClient()

  return useQuery({
    queryKey: useResourceKey('option-types', 'panel-form', 'by-names', names),
    queryFn: async (): Promise<{ data: PanelOptionType[] }> =>
      (await client.optionTypes?.list({ name_in: names, limit: names.length })) ?? { data: [] },
    enabled: names.length > 0 && Boolean(client.optionTypes),
    staleTime: FIVE_MINUTES,
  })
}

type OptionTypeList = { data: PanelOptionType[] } | undefined

/**
 * Writes an added option into every cached list the form reads, rather than
 * refetching: a refetch reads one page and would drop a new type past it. A
 * fetch already under way is cancelled, so its older list cannot overwrite
 * the write.
 */
function useWriteOptionIntoForm() {
  const queryClient = useQueryClient()
  const optionTypesKey = useResourceKey('option-types', 'panel-form')

  return async (update: (optionTypes: PanelOptionType[]) => PanelOptionType[]) => {
    // Only lists already loaded: a first load cancelled here would never
    // finish, and its option types would drop out of the form.
    await queryClient.cancelQueries({
      queryKey: optionTypesKey,
      predicate: (query) => query.state.data !== undefined,
    })
    queryClient.setQueriesData<OptionTypeList>({ queryKey: optionTypesKey }, (list) =>
      list && Array.isArray(list.data) ? { ...list, data: update(list.data) } : list,
    )
    // A first load still under way may answer with the list from before the
    // write: stop it and start it again, so it reads the new option too. A
    // refetch alone would reuse the pending request.
    const pending = queryClient
      .getQueryCache()
      .findAll({ queryKey: optionTypesKey })
      .filter((query) => query.state.data === undefined && query.state.fetchStatus === 'fetching')
    for (const query of pending) {
      await queryClient.cancelQueries({ queryKey: query.queryKey, exact: true })
      void queryClient.refetchQueries({ queryKey: query.queryKey, exact: true })
    }
  }
}

export function useCreateOptionType() {
  const client = getApiClient()
  const writeIntoForm = useWriteOptionIntoForm()

  return useMutation({
    mutationFn: async (params: { label: string; name?: string; kind?: OptionTypeKind }) => {
      const created = (await client.optionTypes?.create?.(params)) as PanelOptionType
      if (created.option_values) return created

      // A name already taken answers that type without its values: read them,
      // or the picker would offer none of the values it already has.
      const { data } = await fetchOptionTypesByIds([created.id])
      return data[0] ?? created
    },
    onSuccess: (created) =>
      // A type already cached is replaced: the answer carries its current values.
      writeIntoForm((optionTypes) =>
        optionTypes.some((optionType) => optionType.id === created.id)
          ? optionTypes.map((optionType) => (optionType.id === created.id ? created : optionType))
          : [...optionTypes, created],
      ),
  })
}

export function useCreateOptionValue(optionTypeId: string) {
  const client = getApiClient()
  const writeIntoForm = useWriteOptionIntoForm()

  return useMutation({
    mutationFn: (params: { label: string; name?: string; color_code?: string }) =>
      client.optionTypes?.optionValues?.create(optionTypeId, params) as Promise<PanelOptionValue>,
    onSuccess: (created) =>
      writeIntoForm((optionTypes) =>
        optionTypes.map((optionType) => {
          const values = optionType.option_values ?? []
          if (optionType.id !== optionTypeId || values.some((value) => value.id === created.id)) {
            return optionType
          }
          return { ...optionType, option_values: [...values, created] }
        }),
      ),
  })
}

/** @deprecated Replaces the whole value list. Use `useCreateOptionValue`. Removed in 6.5. */
export function useUpdateOptionType(id: string) {
  const client = getApiClient()
  const queryClient = useQueryClient()
  const optionTypesKey = useResourceKey('option-types', 'panel-form')

  return useMutation({
    mutationFn: (
      params: { option_values?: Array<{ name: string; label: string }> } & Record<string, unknown>,
    ) => client.optionTypes?.update?.(id, params) as Promise<PanelOptionType>,
    onSuccess: () => {
      void queryClient.invalidateQueries({ queryKey: optionTypesKey })
    },
  })
}

/**
 * Props for the shared multi-select pickers, reading through the registered
 * client so the same card works in either panel.
 */
export function categoryAutocompleteProps(queryKey: string) {
  const client = getApiClient()

  return {
    queryKey,
    search: async (query: string) =>
      (await client.categories?.list({ name_cont: query, limit: 20 })) ?? { data: [] },
    hydrate: async (ids: string[]) =>
      (await client.categories?.list({ id_in: ids, limit: ids.length })) ?? { data: [] },
    getOptionLabel: (category: PanelNamedRecord & { pretty_name?: string }) =>
      category.pretty_name ?? category.name ?? category.id,
  }
}

export function collectionAutocompleteProps(queryKey: string) {
  const client = getApiClient()

  return {
    queryKey,
    search: async (query: string) =>
      (await client.collections?.list({ name_cont: query, limit: 20 })) ?? { data: [] },
    hydrate: async (ids: string[]) =>
      (await client.collections?.list({ id_in: ids, limit: ids.length })) ?? { data: [] },
    getOptionLabel: (collection: PanelCollection) => collection.name ?? collection.id,
  }
}
