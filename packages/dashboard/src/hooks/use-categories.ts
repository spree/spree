import type {
  Category,
  CategoryCreateParams,
  CategoryRepositionParams,
  CategoryUpdateParams,
} from '@spree/admin-sdk'
import {
  adminClient,
  listEveryPage,
  useResourceKey,
  useResourceKeyBuilder,
  useResourceMutation,
} from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import { TRANSLATIONS_QUERY_RESOURCE, useInvalidateTranslations } from './use-translations'

/**
 * Every category of the store, across pages. The tree nests each category
 * under its parent, so a missing page would show its children at the top
 * level and a drag there would save the wrong parent. Sorted by id so pages
 * don't overlap; the tree orders itself by `lft`.
 */
export function listAllCategories() {
  return listEveryPage((page) => adminClient.categories.list({ page, limit: 100, sort: 'id' }))
}

export function useCategories() {
  return useQuery({
    queryKey: useResourceKey('categories'),
    queryFn: listAllCategories,
    staleTime: 1000 * 60 * 5,
  })
}

/** The first 100 categories by name, offered by pickers before anything is typed. */
export function useCategorySuggestions() {
  return useQuery({
    queryKey: useResourceKey('categories', 'suggestions'),
    queryFn: () => adminClient.categories.list({ limit: 100, sort: 'pretty_name' }),
    staleTime: 1000 * 60 * 5,
  })
}

/** Flat name search — used by the search mode of the categories page. */
export function useCategorySearch(query: string) {
  const trimmed = query.trim()
  return useQuery({
    queryKey: useResourceKey('categories', 'search', trimmed),
    queryFn: () => adminClient.categories.list({ search: trimmed, limit: 50, sort: 'pretty_name' }),
    enabled: trimmed.length > 0,
    staleTime: 1000 * 60,
  })
}

export function useCategory(id: string | undefined) {
  return useQuery({
    queryKey: useResourceKey('categories', id ?? 'noop'),
    queryFn: () =>
      adminClient.categories.get(id as string, { expand: ['publications', 'custom_fields'] }),
    enabled: !!id,
  })
}

export function useCreateCategory() {
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<Category, Error, CategoryCreateParams>({
    mutationFn: (params) => adminClient.categories.create(params),
    invalidate: [['categories'], [TRANSLATIONS_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.categories.messages.created'),
    errorMessage: i18n.t('admin.errors.failed_to_create'),
    onSuccess: () => invalidateTranslations(),
  })
}

export function useUpdateCategory(id: string) {
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<Category, Error, CategoryUpdateParams>({
    mutationFn: (params) => adminClient.categories.update(id, params),
    // The nested products list is held back: it prefix-matches
    // `['categories', id]`, and this update runs before the membership flush
    // inside the page's Save — refreshing it there paints the pre-save rows
    // for a frame. The flush refreshes it once, at the end.
    invalidate: [['categories'], ['categories', id], [TRANSLATIONS_QUERY_RESOURCE]],
    doNotInvalidate: ['products'],
    successMessage: i18n.t('admin.categories.messages.updated'),
    errorMessage: i18n.t('admin.errors.failed_to_update'),
    onSuccess: () => invalidateTranslations(),
  })
}

export function useRepositionCategory() {
  return useResourceMutation<Category, Error, { id: string } & CategoryRepositionParams>({
    mutationFn: ({ id, ...params }) => adminClient.categories.reposition(id, params),
    invalidate: [['categories']],
    errorMessage: i18n.t('admin.categories.messages.move_failed'),
  })
}

export function useDeleteCategory() {
  const queryClient = useQueryClient()
  const buildKey = useResourceKeyBuilder()
  const invalidateTranslations = useInvalidateTranslations()

  return useResourceMutation<void, Error, string>({
    mutationFn: (id) => adminClient.categories.delete(id),
    invalidate: [['categories'], [TRANSLATIONS_QUERY_RESOURCE]],
    successMessage: i18n.t('admin.categories.messages.deleted'),
    errorMessage: i18n.t('admin.errors.failed_to_delete'),
    onSuccess: (_data, id) => {
      queryClient.removeQueries({ queryKey: buildKey('categories', id) })
      invalidateTranslations()
    },
  })
}

// ---------------------------------------------------------------------------
// Products within a category (manual membership + ordering)
// ---------------------------------------------------------------------------

const categoryProductsKey = (categoryId: string) => ['categories', categoryId, 'products'] as const

/**
 * One page of the products classified under a category, ordered by
 * classification position.
 *
 * Paginated rather than capped: a category can hold thousands of products, and
 * a single truncated fetch would hide the rest with no way to reach them.
 */
export function useCategoryProducts(categoryId: string | undefined, page = 1, limit = 25) {
  return useQuery({
    queryKey: useResourceKey('categories', categoryId ?? 'noop', 'products', `${page}:${limit}`),
    queryFn: () => listCategoryProductsPage(categoryId as string, page, limit),
    enabled: !!categoryId,
    // Keep the current page visible while the next one loads, so the table
    // doesn't blank out between pages.
    placeholderData: (previous) => previous,
  })
}

/** Paginated category membership fetch for picker exclusion. */
export function listCategoryProductsPage(categoryId: string, page: number, limit = 100) {
  return adminClient.categories.products.list(categoryId, { page, limit })
}

/** Add one or many products to a category in a single request. */
export function useAddCategoryProducts(categoryId: string) {
  return useResourceMutation<unknown, Error, string[]>({
    mutationFn: (productIds) => adminClient.categories.products.create(categoryId, productIds),
    // No invalidate: this runs inside the page's Save, and the parent's own
    // update mutation already invalidates `['categories']`, which prefix-matches
    // the products list. Invalidating here too refetches mid-flush — once
    // before the membership is written — which renders the pre-save list for a
    // frame before the final state lands.
    // Silent: this runs inside the page's Save, whose own mutation reports
    // the outcome — a second toast per flush would stack on it.
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

/** Remove many products from a category in one request. */
export function useRemoveCategoryProducts(categoryId: string) {
  return useResourceMutation<unknown, Error, string[]>({
    mutationFn: (productIds) => adminClient.categories.products.delete(categoryId, productIds),
    // No invalidate: this runs inside the page's Save, and the parent's own
    // update mutation already invalidates `['categories']`, which prefix-matches
    // the products list. Invalidating here too refetches mid-flush — once
    // before the membership is written — which renders the pre-save list for a
    // frame before the final state lands.
    // Silent: this runs inside the page's Save, whose own mutation reports
    // the outcome — a second toast per flush would stack on it.
    successMessage: false,
    errorMessage: i18n.t('admin.errors.failed_to_update'),
  })
}

export function useRepositionCategoryProduct(categoryId: string) {
  return useResourceMutation<void, Error, { productId: string; new_position: number }>({
    mutationFn: ({ productId, new_position }) =>
      adminClient.categories.products.reposition(categoryId, productId, { new_position }),
    invalidate: [categoryProductsKey(categoryId)],
    errorMessage: i18n.t('admin.categories.messages.move_failed'),
  })
}

/**
 * Shared config for any `<ResourceMultiAutocomplete>` picking categories
 * (product edit page, bulk-action dialog, promotion-rule editor). Pass a
 * unique `queryKey` per instance so independent caches don't collide.
 */
export function categoryAutocompleteProps(queryKey: string) {
  return {
    queryKey,
    search: (q: string) =>
      adminClient.categories.list({
        search: q,
        limit: 100,
        sort: 'pretty_name',
        fields: ['pretty_name', 'name'],
      }),
    hydrate: (ids: string[]) => adminClient.categories.list({ id_in: ids, limit: ids.length }),
    getOptionLabel: (c: Category) => c.pretty_name ?? c.name ?? c.id,
    placeholder: i18n.t('admin.products.category_search_placeholder'),
    emptyText: i18n.t('admin.products.no_categories_found'),
  }
}
