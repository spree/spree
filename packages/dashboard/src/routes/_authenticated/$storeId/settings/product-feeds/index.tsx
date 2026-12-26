import type { DataFeed, DataFeedType } from '@spree/admin-sdk'
import { PageHeader, Subject, usePermissions } from '@spree/dashboard-core'
import {
  Button,
  Card,
  ErrorState,
  ProviderRow,
  RelativeTime,
  Skeleton,
  Switch,
  useConfirm,
} from '@spree/dashboard-ui'
import { createFileRoute, Link, useNavigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { DataFeedFileBadge } from '../../../../../components/spree/data-feed-file-badge'
import {
  useDataFeedRun,
  useDataFeeds,
  useDataFeedTypes,
  useEnableDataFeed,
  useUpdateDataFeed,
} from '../../../../../hooks/use-data-feeds'
import { type DataFeedRun, dataFeedRun, dataFeedState } from '../../../../../lib/data-feed-files'

export const Route = createFileRoute('/_authenticated/$storeId/settings/product-feeds/')({
  component: ProductFeedsPage,
})

function ProductFeedsPage() {
  const { t } = useTranslation()
  const [run, setRun] = useDataFeedRun()
  const types = useDataFeedTypes()
  const feeds = useDataFeeds(run)
  const error = types.error ?? feeds.error

  return (
    <div className="flex flex-col gap-8">
      <PageHeader
        docsPath="settings/product-feeds"
        title={t('admin.data_feeds.title')}
        description={t('admin.data_feeds.description')}
      />

      {types.data && feeds.data ? (
        <Card>
          <ul className="divide-y divide-border-subtle">
            {types.data.data.map((type) => {
              const feed = feeds.data.data.find((entry) => entry.type === type.type)
              return feed ? (
                <EnabledFeedRow
                  key={type.type}
                  type={type}
                  feed={feed}
                  run={run}
                  onActivated={() => setRun({ ...dataFeedRun(feed.files), feedId: feed.id })}
                />
              ) : (
                <AvailableFeedRow
                  key={type.type}
                  type={type}
                  slugTaken={feeds.data.data.some((entry) => entry.slug === type.type)}
                />
              )
            })}
          </ul>
        </Card>
      ) : error ? (
        <ErrorState
          error={error}
          onRetry={() => {
            void types.refetch()
            void feeds.refetch()
          }}
        />
      ) : (
        <Skeleton className="h-16 w-full" />
      )}
    </div>
  )
}

/** A type the store has a feed of, turned on or off. */
function EnabledFeedRow({
  type,
  feed,
  run,
  onActivated,
}: {
  type: DataFeedType
  feed: DataFeed
  run: DataFeedRun | null
  onActivated: () => void
}) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const { permissions } = usePermissions()
  const updateMutation = useUpdateDataFeed(feed.id, { showValidationErrors: true })
  const confirm = useConfirm()
  const files = feed.files ?? []
  const state = dataFeedState(feed, run)
  const generatedAt = files
    .flatMap((file) => file.generated_at ?? [])
    .sort()
    .at(-1)

  async function handleToggle(active: boolean) {
    const confirmed =
      active ||
      (await confirm({
        title: t('admin.data_feeds.turn_off_confirm.title', { name: type.label }),
        message: t('admin.fields.data_feed.active.help'),
        variant: 'destructive',
        confirmLabel: t('admin.data_feeds.turn_off_confirm.confirm'),
      }))
    if (confirmed) updateMutation.mutate({ active }, { onSuccess: () => active && onActivated() })
  }

  return (
    <ProviderRow
      data-feed-type={type.type}
      name={type.label}
      logoUrl={type.logo_url}
      status={feed.active ? 'active' : 'inactive'}
      statusLabel={feed.active ? t('admin.fields.active.label') : t('admin.data_feeds.inactive')}
      badges={state && state !== 'ready' && <DataFeedFileBadge state={state} />}
      description={type.description}
      details={
        generatedAt && (
          <p className="text-muted-foreground text-xs">
            {t('admin.data_feeds.files.title')}: {files.length}
            {' · '}
            {t('admin.data_feeds.files.generated_at')}: <RelativeTime iso={generatedAt} />
          </p>
        )
      }
      actions={
        <>
          <Switch
            checked={updateMutation.isPending ? !feed.active : feed.active}
            disabled={!permissions.can('update', Subject.DataFeed) || updateMutation.isPending}
            aria-label={t('admin.integrations.toggle_label', { name: type.label })}
            onCheckedChange={handleToggle}
          />
          <Button variant="outline" size="sm" asChild>
            <Link
              to="/$storeId/settings/product-feeds/$dataFeedId"
              params={{ storeId, dataFeedId: feed.id }}
            >
              {t('admin.data_feeds.manage')}
            </Link>
          </Button>
        </>
      }
    />
  )
}

function AvailableFeedRow({ type, slugTaken }: { type: DataFeedType; slugTaken: boolean }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const navigate = useNavigate()
  const { permissions } = usePermissions()
  const enableMutation = useEnableDataFeed()

  return (
    <ProviderRow
      data-feed-type={type.type}
      name={type.label}
      logoUrl={type.logo_url}
      status="not_connected"
      statusLabel={t('admin.data_feeds.not_enabled')}
      description={type.description}
      actions={
        permissions.can('create', Subject.DataFeed) && (
          <Button
            size="sm"
            disabled={enableMutation.isPending}
            onClick={() =>
              enableMutation.mutate(
                { ...type, slugTaken },
                {
                  // Its page has the addresses to give the shopping service.
                  onSuccess: (feed) =>
                    navigate({
                      to: '/$storeId/settings/product-feeds/$dataFeedId',
                      params: { storeId, dataFeedId: feed.id },
                    }),
                },
              )
            }
          >
            {t('admin.data_feeds.enable')}
          </Button>
        )
      }
    />
  )
}
