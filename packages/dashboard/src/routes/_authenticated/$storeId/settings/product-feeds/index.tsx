import { zodResolver } from '@hookform/resolvers/zod'
import type { DataFeed } from '@spree/admin-sdk'
import {
  adminClient,
  Can,
  mapSpreeErrorsToForm,
  ResourceTable,
  resourceSearchSchema,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import {
  Button,
  RowActions,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  useConfirm,
  useRowClickBridge,
} from '@spree/dashboard-ui'
import { PlusIcon, RotateCcwIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { DataFeedFormFields } from '../../../../../components/spree/data-feed-form'
import {
  useCreateDataFeed,
  useDeleteDataFeed,
  useRegenerateDataFeed,
} from '../../../../../hooks/use-data-feeds'
import {
  DATA_FEED_DEFAULTS,
  type DataFeedFormValues,
  dataFeedFormSchema,
  dataFeedValuesToParams,
} from '../../../../../schemas/data-feed'
import '../../../../../tables/data-feeds'

const productFeedsSearchSchema = resourceSearchSchema.extend({
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/product-feeds/')({
  validateSearch: productFeedsSearchSchema,
  component: ProductFeedsPage,
})

function ProductFeedsPage() {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const search = Route.useSearch() as z.infer<typeof productFeedsSearchSchema>
  const navigate = useNavigate()
  const confirm = useConfirm()
  const deleteMutation = useDeleteDataFeed()
  const regenerateMutation = useRegenerateDataFeed()
  const { permissions } = usePermissions()
  const canUpdate = permissions.can('update', Subject.DataFeed)

  const openFeed = (id: string, edit = false) =>
    navigate({
      to: '/$storeId/settings/product-feeds/$dataFeedId',
      params: { storeId, dataFeedId: id },
      search: (edit ? { edit: true } : {}) as never,
    })

  const setCreating = (creating: boolean) =>
    navigate({
      replace: !creating,
      search: (prev: Record<string, unknown>) => {
        const { new: _new, ...rest } = prev
        return (creating ? { ...rest, new: true } : rest) as never
      },
    })

  useRowClickBridge('data-data-feed-id', (id: string) => openFeed(id))

  async function handleDelete(feed: DataFeed) {
    const ok = await confirm({
      title: t('admin.data_feeds.delete_confirm.title'),
      message: t('admin.data_feeds.delete_confirm.message', { name: feed.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (ok) await deleteMutation.mutateAsync(feed.id).catch(() => undefined)
  }

  return (
    <>
      <ResourceTable<DataFeed>
        tableKey="data-feeds"
        queryKey="data-feeds"
        queryFn={(params) => adminClient.dataFeeds.list(params)}
        defaultParams={{ expand: ['files'] }}
        // A run changes the files in the background, so a cached page is never fresh.
        staleTime={0}
        searchParams={search}
        rowActions={(feed) => (
          <RowActions
            actions={[
              {
                key: 'edit',
                label: t('admin.actions.edit'),
                visible: canUpdate,
                onSelect: () => openFeed(feed.id, true),
              },
              {
                key: 'regenerate',
                label: t('admin.data_feeds.regenerate'),
                icon: <RotateCcwIcon className="size-4" />,
                visible: canUpdate && feed.active,
                disabled: regenerateMutation.isPending,
                onSelect: () => regenerateMutation.mutate(feed.id),
              },
              {
                key: 'delete',
                destructive: true,
                visible: permissions.can('destroy', Subject.DataFeed),
                disabled: deleteMutation.isPending,
                onSelect: () => handleDelete(feed),
              },
            ]}
          />
        )}
        actions={
          <Can I="create" a={Subject.DataFeed}>
            <Button size="sm" className="h-[2.125rem]" onClick={() => setCreating(true)}>
              <PlusIcon className="size-4" />
              {t('admin.data_feeds.new_cta')}
            </Button>
          </Can>
        }
      />

      {search.new && (
        <CreateDataFeedSheet
          onClose={() => setCreating(false)}
          onCreated={(feed) => openFeed(feed.id)}
        />
      )}
    </>
  )
}

function CreateDataFeedSheet({
  onClose,
  onCreated,
}: {
  onClose: () => void
  onCreated: (feed: DataFeed) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateDataFeed()
  const form = useForm<DataFeedFormValues>({
    resolver: zodResolver(dataFeedFormSchema),
    defaultValues: DATA_FEED_DEFAULTS,
  })

  async function onSubmit(values: DataFeedFormValues) {
    try {
      onCreated(
        await createMutation.mutateAsync({ type: values.type, ...dataFeedValuesToParams(values) }),
      )
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open onOpenChange={(open) => !open && onClose()}>
      <SheetContent className="sm:max-w-xl">
        <SheetHeader>
          <SheetTitle>{t('admin.data_feeds.create_title')}</SheetTitle>
          <SheetDescription>{t('admin.data_feeds.create_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <DataFeedFormFields form={form} creating />
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={onClose}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {form.formState.isSubmitting
                ? t('admin.actions.creating')
                : t('admin.data_feeds.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
