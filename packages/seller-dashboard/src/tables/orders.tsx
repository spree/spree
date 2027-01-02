import { ORDER_PAYMENT_STATUSES } from '@spree/core'
import { defineTable, FILTERABLE_ORDER_FULFILLMENT_STATUSES, Money } from '@spree/dashboard-core'
import { RelativeTime, ResourceNameCell, StatusBadge } from '@spree/dashboard-ui'
import { ShoppingCartIcon } from '@spree/dashboard-ui/icons'
import type { Order } from '@spree/seller-sdk'
import i18n from 'i18next'
import { useStoreTimezone } from '../hooks/use-store-timezone'

/**
 * How long ago an order was placed, with the date in the marketplace's
 * timezone on hover. Its own component because `render` cannot call hooks.
 */
function OrderDate({ iso }: { iso: string | null }) {
  return <RelativeTime iso={iso} timezone={useStoreTimezone()} />
}

defineTable<Order>('seller-orders', {
  title: i18n.t('orders.title'),
  description: i18n.t('orders.subtitle'),
  docsPath: 'sellers/seller-panel#orders',
  searchParam: 'number_cont',
  searchPlaceholder: i18n.t('orders.search_placeholder'),
  defaultSort: { field: 'completed_at', direction: 'desc' },
  emptyIcon: <ShoppingCartIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('orders.empty'),
  columns: [
    {
      key: 'number',
      label: i18n.t('orders.columns.number'),
      sortable: true,
      default: true,
      render: (order) => (
        <ResourceNameCell id={order.id} dataAttr="data-order-id" name={`#${order.number}`} />
      ),
    },
    {
      key: 'completed_at',
      label: i18n.t('orders.columns.placed'),
      sortable: true,
      filterable: true,
      filterType: 'date',
      quickFilter: true,
      default: true,
      className: 'text-base text-muted-foreground whitespace-nowrap',
      render: (order) => <OrderDate iso={order.completed_at} />,
    },
    {
      key: 'payment_status',
      label: i18n.t('orders.columns.payment'),
      sortable: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: ORDER_PAYMENT_STATUSES.map((status) => ({
        value: status,
        label: i18n.t(`orders.payment_statuses.${status}`),
      })),
      quickFilter: true,
      default: true,
      render: (order) =>
        order.payment_status ? (
          <StatusBadge
            status={order.payment_status}
            label={i18n.t(`orders.payment_statuses.${order.payment_status}`)}
          />
        ) : (
          '—'
        ),
    },
    {
      key: 'fulfillment_status',
      label: i18n.t('orders.columns.fulfillment'),
      sortable: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: FILTERABLE_ORDER_FULFILLMENT_STATUSES.map((status) => ({
        value: status,
        label: i18n.t(`orders.fulfillment_statuses.${status}`),
      })),
      quickFilter: true,
      default: true,
      render: (order) =>
        order.fulfillment_status ? (
          <StatusBadge
            status={order.fulfillment_status}
            label={i18n.t(`orders.fulfillment_statuses.${order.fulfillment_status}`)}
          />
        ) : (
          '—'
        ),
    },
    {
      key: 'total_quantity',
      label: i18n.t('orders.columns.items'),
      sortable: true,
      default: true,
      className: 'text-right tabular-nums text-base text-muted-foreground',
      render: (order) => i18n.t('orders.item_count', { count: order.total_quantity ?? 0 }),
    },
    {
      key: 'total',
      label: i18n.t('orders.columns.total'),
      sortable: true,
      filterable: true,
      filterType: 'number',
      default: true,
      className: 'text-right tabular-nums whitespace-nowrap font-medium',
      render: (order) => <Money amount={order.total} currency={order.currency} />,
    },
    {
      // Only for finding canceled orders: the other columns say how the rest
      // are doing, and a draft never reaches a seller.
      key: 'status',
      label: i18n.t('admin.fields.status.label'),
      filterable: true,
      filterType: 'enum',
      filterOptions: ['placed', 'canceled'].map((status) => ({
        value: status,
        label: i18n.t(`orders.statuses.${status}`),
      })),
      quickFilter: true,
      displayable: false,
    },
    {
      // Paid orders with no invoice or receipt yet: what the marketplace will
      // ask this seller for.
      key: 'missing_invoice',
      label: i18n.t('orders.columns.missing_invoice'),
      ransackScope: true,
      filterable: true,
      filterType: 'boolean',
      booleanLabels: {
        true: i18n.t('orders.filters.missing_invoice'),
        false: i18n.t('orders.filters.has_invoice'),
      },
      displayable: false,
    },
  ],
})
