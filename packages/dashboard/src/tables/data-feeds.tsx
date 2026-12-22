import type { DataFeed } from '@spree/admin-sdk'
import { defineTable } from '@spree/dashboard-core'
import { ActiveBadge, RelativeTime, ResourceNameCell } from '@spree/dashboard-ui'
import { RssIcon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'
import { DataFeedFileBadge } from '../components/spree/data-feed-file-badge'
import { DataFeedTypeLabel } from '../components/spree/data-feed-type-label'

defineTable<DataFeed>('data-feeds', {
  docsPath: 'settings/product-feeds',
  description: i18n.t('admin.table_descriptions.data_feeds'),
  title: i18n.t('admin.data_feeds.title'),
  searchParam: 'search',
  searchPlaceholder: i18n.t('admin.data_feeds.search_placeholder'),
  defaultSort: { field: 'name', direction: 'asc' },
  emptyIcon: <RssIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('admin.data_feeds.empty'),
  columns: [
    {
      key: 'name',
      label: i18n.t('admin.fields.name.label'),
      sortable: true,
      filterable: true,
      default: true,
      render: (feed) => (
        <ResourceNameCell id={feed.id} dataAttr="data-data-feed-id" name={feed.name} />
      ),
    },
    {
      key: 'type',
      label: i18n.t('admin.fields.data_feed.type.label'),
      default: true,
      render: (feed) => <DataFeedTypeLabel type={feed.type} />,
    },
    {
      key: 'active',
      label: i18n.t('admin.fields.status.label'),
      sortable: true,
      filterable: true,
      filterType: 'boolean',
      default: true,
      render: (feed) => (
        <ActiveBadge
          active={feed.active}
          activeLabel={i18n.t('admin.fields.active.label')}
          inactiveLabel={i18n.t('admin.data_feeds.inactive')}
        />
      ),
    },
    {
      key: 'files',
      label: i18n.t('admin.data_feeds.files.title'),
      default: true,
      render: (feed) => {
        const failure = feed.files?.find((file) => file.error_code)?.error_code
        return (
          <span className="inline-flex items-center gap-3">
            <span className="tabular-nums">{feed.files?.length ?? 0}</span>
            {failure && <DataFeedFileBadge state={failure} />}
          </span>
        )
      },
    },
    {
      key: 'generated_at',
      label: i18n.t('admin.data_feeds.files.generated_at'),
      default: true,
      render: (feed) => {
        const latest = feed.files
          ?.map((file) => file.generated_at)
          .filter((time) => time !== null)
          .sort()
          .at(-1)
        return latest ? <RelativeTime iso={latest} /> : '—'
      },
    },
  ],
})
