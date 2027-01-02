import { CLAIM_STATUSES, EXCHANGE_STATUSES, RETURN_STATUSES } from '@spree/core'
import { defineTable, Money, useTenantId } from '@spree/dashboard-core'
import { RelativeTime, StatusBadge } from '@spree/dashboard-ui'
import { RepeatIcon, RotateCcwIcon, ShieldAlertIcon } from '@spree/dashboard-ui/icons'
import type { Claim, Exchange, Return } from '@spree/seller-sdk'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'

type PostSaleRecord = Return | Exchange | Claim

/**
 * The record's own number, linking to the order it belongs to: that page is
 * where it is acted on.
 */
function NumberCell({ record }: { record: PostSaleRecord }) {
  const sellerId = useTenantId()

  if (!record.order_id) return <>{record.number}</>

  return (
    <Link
      to="/$sellerId/orders/$orderId"
      params={{ sellerId, orderId: record.order_id }}
      className="font-medium text-foreground no-underline"
    >
      {record.number}
    </Link>
  )
}

const numberColumn = {
  key: 'number',
  label: i18n.t('admin.fields.number.label'),
  sortable: true,
  filterable: true,
  default: true,
  render: (record: PostSaleRecord) => <NumberCell record={record} />,
}

const orderColumn = {
  key: 'order',
  label: i18n.t('orders.columns.number'),
  default: true,
  render: (record: PostSaleRecord) => record.order_number,
}

const createdColumn = {
  key: 'created_at',
  label: i18n.t('admin.fields.created_at.label'),
  sortable: true,
  default: true,
  render: (record: PostSaleRecord) => <RelativeTime iso={record.created_at} />,
}

function statusColumn(values: readonly string[]) {
  const label = (value: string) => i18n.t(`orders.post_sale.statuses.${value}`)

  return {
    key: 'status',
    label: i18n.t('admin.fields.status.label'),
    sortable: true,
    filterable: true,
    filterType: 'enum' as const,
    filterOptions: values.map((value) => ({ value, label: label(value) })),
    quickFilter: true,
    default: true,
    render: (record: PostSaleRecord) => (
      <StatusBadge status={record.status} label={label(record.status)} />
    ),
  }
}

defineTable<Return>('seller-returns', {
  title: i18n.t('nav.returns'),
  description: i18n.t('orders.post_sale.returns.subtitle'),
  docsPath: 'sellers/seller-panel#orders',
  searchParam: 'search',
  searchPlaceholder: i18n.t('orders.post_sale.search_placeholder'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <RotateCcwIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('orders.post_sale.returns.empty'),
  columns: [
    numberColumn,
    statusColumn(RETURN_STATUSES),
    orderColumn,
    {
      key: 'refund_total',
      label: i18n.t('orders.post_sale.returns.refund_total'),
      default: true,
      className: 'text-right tabular-nums whitespace-nowrap font-medium',
      render: (record) => <Money amount={record.refund_total} currency={record.currency} />,
    },
    createdColumn,
  ],
})

defineTable<Exchange>('seller-exchanges', {
  title: i18n.t('nav.exchanges'),
  description: i18n.t('orders.post_sale.exchanges.subtitle'),
  docsPath: 'sellers/seller-panel#orders',
  searchParam: 'search',
  searchPlaceholder: i18n.t('orders.post_sale.search_placeholder'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <RepeatIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('orders.post_sale.exchanges.empty'),
  columns: [
    numberColumn,
    statusColumn(EXCHANGE_STATUSES),
    orderColumn,
    {
      key: 'price_difference',
      label: i18n.t('orders.post_sale.exchanges.price_difference'),
      default: true,
      className: 'text-right tabular-nums whitespace-nowrap font-medium',
      render: (record) => <Money amount={record.price_difference} currency={record.currency} />,
    },
    createdColumn,
  ],
})

defineTable<Claim>('seller-claims', {
  title: i18n.t('nav.claims'),
  description: i18n.t('orders.post_sale.claims.subtitle'),
  docsPath: 'sellers/seller-panel#orders',
  searchParam: 'search',
  searchPlaceholder: i18n.t('orders.post_sale.search_placeholder'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <ShieldAlertIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('orders.post_sale.claims.empty'),
  columns: [numberColumn, statusColumn(CLAIM_STATUSES), orderColumn, createdColumn],
})
