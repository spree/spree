import { defineTable } from '@spree/dashboard-core'
import { RelativeTime, ResourceNameCell, TruncatedText } from '@spree/dashboard-ui'
import { ScrollTextIcon } from '@spree/dashboard-ui/icons'
import type { Policy } from '@spree/seller-sdk'
import i18n from 'i18next'

defineTable<Policy>('seller-policies', {
  title: i18n.t('policies.title'),
  searchParam: 'search',
  searchPlaceholder: i18n.t('policies.search_placeholder'),
  defaultSort: { field: 'name', direction: 'asc' },
  emptyIcon: <ScrollTextIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('policies.empty.title'),
  columns: [
    {
      key: 'name',
      label: i18n.t('policies.columns.name'),
      sortable: true,
      default: true,
      render: (policy) => (
        <ResourceNameCell
          id={policy.id}
          dataAttr="data-policy-id"
          name={policy.name}
          secondary={policy.slug}
        />
      ),
    },
    {
      key: 'body',
      label: i18n.t('policies.fields.body'),
      default: true,
      // An empty legal page is what a seller most needs to spot.
      render: (policy) =>
        policy.body?.trim() ? (
          <TruncatedText>{policy.body}</TruncatedText>
        ) : (
          <span className="text-muted-foreground">{i18n.t('policies.no_content')}</span>
        ),
    },
    {
      key: 'updated_at',
      label: i18n.t('policies.columns.updated'),
      sortable: true,
      default: true,
      render: (policy) => <RelativeTime iso={policy.updated_at} />,
    },
  ],
})
