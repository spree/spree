import type { CartSummary } from '@spree/admin-sdk'
import { CART_STATUSES } from '@spree/core'
import { defineTable, Money } from '@spree/dashboard-core'
import { RelativeTime, StatusBadge } from '@spree/dashboard-ui'
import { ShoppingCartIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'

function statusLabel(value: string): string {
  return i18n.t(`admin.carts.statuses.${value}`)
}

/**
 * Carts that never became an order, active and abandoned. Read-only: a cart
 * has no page of its own, so a customer's cart links to the customer.
 */
defineTable<CartSummary>('carts', {
  title: i18n.t('admin.nav.carts'),
  description: i18n.t('admin.table_descriptions.carts'),
  docsPath: 'orders/carts',
  searchParam: 'search',
  searchPlaceholder: i18n.t('admin.carts.search_placeholder'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <ShoppingCartIcon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('admin.carts.empty'),
  columns: [
    {
      key: 'email',
      label: i18n.t('admin.fields.email.label'),
      sortable: true,
      default: true,
      render: (cart) =>
        cart.customer_id ? (
          <Link
            to={'/$storeId/customers/$customerId' as string}
            params={{ customerId: cart.customer_id }}
            className="font-medium text-foreground no-underline"
          >
            {cart.email ?? '—'}
          </Link>
        ) : (
          (cart.email ?? '—')
        ),
    },
    {
      key: 'name',
      label: i18n.t('admin.fields.name.label'),
      default: true,
      render: (cart) => cart.name ?? '—',
    },
    {
      // A scope rather than a column: the status is worked out from the
      // store's abandoned-cart window, the way the reports count it.
      key: 'status',
      label: i18n.t('admin.fields.status.label'),
      ransackAttribute: 'with_status',
      ransackScope: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: CART_STATUSES.map((value) => ({ value, label: statusLabel(value) })),
      quickFilter: true,
      default: true,
      render: (cart) => <StatusBadge status={cart.status} label={statusLabel(cart.status)} />,
    },
    {
      // Whether the shopper can be followed up: they gave an email, or are a
      // signed-in customer.
      key: 'contactable',
      label: i18n.t('admin.carts.contact'),
      ransackAttribute: 'contactable',
      ransackScope: true,
      filterable: true,
      filterType: 'boolean',
      booleanLabels: {
        true: i18n.t('admin.carts.contactable.true'),
        false: i18n.t('admin.carts.contactable.false'),
      },
      quickFilter: true,
      displayable: false,
    },
    {
      key: 'created_at',
      label: i18n.t('admin.carts.started'),
      sortable: true,
      default: true,
      className: 'text-base text-muted-foreground whitespace-nowrap',
      render: (cart) => <RelativeTime iso={cart.created_at} />,
    },
    {
      key: 'updated_at',
      label: i18n.t('admin.carts.last_activity'),
      sortable: true,
      default: true,
      className: 'text-base text-muted-foreground whitespace-nowrap',
      render: (cart) => <RelativeTime iso={cart.updated_at} />,
    },
    {
      key: 'total_quantity',
      label: i18n.t('admin.carts.items'),
      sortable: true,
      default: true,
      className: 'text-right tabular-nums',
      render: (cart) => cart.total_quantity,
    },
    {
      key: 'total',
      label: i18n.t('admin.carts.total'),
      sortable: true,
      default: true,
      className: 'text-right tabular-nums whitespace-nowrap font-medium',
      render: (cart) => <Money amount={cart.total} currency={cart.currency} />,
    },
  ],
})
