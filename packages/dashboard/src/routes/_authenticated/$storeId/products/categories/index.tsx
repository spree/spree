import type { Category } from '@spree/admin-sdk'
import { Can, PageHeader, Subject } from '@spree/dashboard-core'
import {
  Button,
  Card,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  useConfirm,
} from '@spree/dashboard-ui'
import { PlusIcon, SearchIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useDeferredValue, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { CategoryList } from '../../../../../components/spree/categories/category-list'
import { CategoryTree } from '../../../../../components/spree/categories/category-tree'
import { ResourceTranslationsDialog } from '../../../../../components/spree/translations/resource-translations-dialog'
import {
  useCategories,
  useCategorySearch,
  useDeleteCategory,
  useRepositionCategory,
} from '../../../../../hooks/use-categories'

export const Route = createFileRoute('/_authenticated/$storeId/products/categories/')({
  component: CategoriesPage,
})

function CategoriesPage() {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const navigate = useNavigate()
  const { data, isLoading, error } = useCategories()
  const deleteMutation = useDeleteCategory()
  const confirm = useConfirm()
  const repositionMutation = useRepositionCategory()

  const [translateId, setTranslateId] = useState<string | null>(null)

  const [search, setSearch] = useState('')
  const deferredSearch = useDeferredValue(search)
  const searching = deferredSearch.trim().length > 0
  const {
    data: searchData,
    isLoading: searchLoading,
    error: searchError,
  } = useCategorySearch(deferredSearch)
  const activeError = searching ? searchError : error

  function openCategory(category: Category) {
    navigate({
      to: '/$storeId/products/categories/$categoryId',
      params: { storeId, categoryId: category.id },
    })
  }

  async function handleDelete(category: Category) {
    const ok = await confirm({
      title: t('admin.categories.delete_label'),
      message: t('admin.categories.delete_confirm', { name: category.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(category.id)
  }

  function handleReorder(id: string, parentId: string | null, position: number) {
    repositionMutation.mutate({ id, new_parent_id: parentId, new_position: position })
  }

  const rowHandlers = {
    onEdit: openCategory,
    onTranslate: (c: Category) => setTranslateId(c.id),
    onDelete: handleDelete,
    deleting: deleteMutation.isPending,
  }

  return (
    <>
      {/* The same shell `ResourceTable` builds: the page's own header on the
          sheet, the search under it, and a borderless card holding only the tree. */}
      <div className="flex flex-col gap-3">
        <PageHeader
          sticky={false}
          title={t('admin.categories.title')}
          description={t('admin.table_descriptions.categories')}
          docsPath="products/categories"
          actions={
            <Can I="create" a={Subject.Category}>
              <Button
                onClick={() =>
                  navigate({ to: '/$storeId/products/categories/new', params: { storeId } })
                }
              >
                <PlusIcon className="size-4" />
                {t('admin.categories.add_cta')}
              </Button>
            </Can>
          }
        />

        <InputGroup className="lg:w-[300px]">
          <InputGroupAddon>
            <SearchIcon className="size-4 text-muted-foreground" />
          </InputGroupAddon>
          <InputGroupInput
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder={t('admin.categories.search_placeholder')}
          />
        </InputGroup>

        <Card className="gap-0 overflow-x-clip rounded-none border-0 bg-transparent shadow-none">
          {activeError ? (
            <p className="p-6 text-destructive" role="alert">
              {t('admin.categories.load_failed')}
            </p>
          ) : searching ? (
            <CategoryList
              categories={searchData?.data ?? []}
              loading={searchLoading}
              {...rowHandlers}
            />
          ) : (
            <CategoryTree
              // Collapsed branches are seeded on mount, so mount again once
              // the categories arrive.
              key={isLoading ? 'loading' : 'loaded'}
              categories={data?.data ?? []}
              loading={isLoading}
              {...rowHandlers}
              onReorder={handleReorder}
            />
          )}
        </Card>
      </div>

      {translateId && (
        <ResourceTranslationsDialog
          resourceType="category"
          resourceId={translateId}
          open
          onOpenChange={(o) => !o && setTranslateId(null)}
        />
      )}
    </>
  )
}
