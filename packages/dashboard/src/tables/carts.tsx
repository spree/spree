import type { CartSummary } from '@spree/admin-sdk'
import { CART_STATUSES } from '@spree/core'
import { defineTable, LocaleLabel, Money } from '@spree/dashboard-core'
import { CurrencyLabel, RelativeTime, StatusBadge } from '@spree/dashboard-ui'
import { ShoppingCartIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import i18n from 'i18next'
import { cartReference } from '../components/spree/carts/cart-cards'
import { AgentUserAgentCell } from '../components/spree/orders/agent-user-agent-cell'
import { channelAutocompleteProps } from '../hooks/use-channels'
import { customerAutocompleteProps } from '../hooks/use-customers'
import { marketAutocompleteProps } from '../hooks/use-markets'
import { sellerAutocompleteProps } from '../hooks/use-sellers'

function statusLabel(value: string): string {
  return i18n.t(`admin.carts.statuses.${value}`)
}

/**
 * Carts that never became an order, active and abandoned. Each row opens its
 * cart, whose page links on to the customer.
 */
defineTable<CartSummary>('carts', {
  title: i18n.t('admin.nav.carts'),
  description: i18n.t('admin.table_descriptions.carts'),
  docsPath: 'orders/carts',
  searchParam: 'search',
  searchPlaceholder: i18n.t('admin.carts.search_placeholder'),
  defaultSort: { field: 'created_at', direction: 'desc' },
  emptyIcon: <ShoppingCartIcon />,
  emptyMessage: i18n.t('admin.carts.empty'),
  columns: [
    {
      key: 'id',
      label: i18n.t('admin.fields.id.label'),
      default: true,
      render: (cart) => (
        <Link
          to={'/$storeId/orders/carts/$cartId' as string}
          params={{ cartId: cart.id }}
          className="font-medium text-foreground no-underline transition-colors hover:text-link"
        >
          {cartReference(cart.id)}
        </Link>
      ),
    },
    {
      key: 'email',
      label: i18n.t('admin.fields.email.label'),
      sortable: true,
      default: true,
      // Opens the cart. A guest who gave no email still gets a link, so
      // every row leads to its cart.
      render: (cart) => (
        <Link
          to={'/$storeId/orders/carts/$cartId' as string}
          params={{ cartId: cart.id }}
          className="group font-medium text-foreground no-underline transition-colors hover:text-link"
        >
          {cart.email ?? (
            <span className="text-muted-foreground transition-colors group-hover:text-link">
              {i18n.t('admin.carts.no_email')}
            </span>
          )}
        </Link>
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
      filterable: true,
      filterType: 'number',
      render: (cart) => <Money amount={cart.total} currency={cart.currency} />,
    },
    // The draft order list's filters, defined as the orders table defines
    // them. A cart has no seller of its own, as it can span several, so the
    // seller filter finds the carts holding an item from that seller.
    {
      key: 'customer',
      label: i18n.t('admin.orders.columns.customer'),
      filterable: true,
      filterType: 'resource',
      filterResource: customerAutocompleteProps('carts-table-customer-filter'),
      ransackAttribute: 'customer_id',
      displayable: false,
    },
    {
      key: 'channel',
      label: i18n.t('admin.fields.order.channel.label'),
      filterable: true,
      filterType: 'resource',
      filterResource: channelAutocompleteProps(),
      ransackAttribute: 'channel_id',
      expand: 'channel',
      default: true,
      className: 'text-base text-muted-foreground',
      render: (cart) => cart.channel?.name ?? '—',
    },
    {
      key: 'po_number',
      label: i18n.t('admin.orders.columns.po_number'),
      sortable: true,
      filterable: true,
      default: false,
      className: 'text-base text-muted-foreground',
      render: (cart) => cart.po_number ?? '—',
    },
    // Shows what the agent sent, the value the filter and sort work on.
    {
      key: 'agent_user_agent',
      label: i18n.t('admin.orders.columns.agent'),
      sortable: true,
      filterable: true,
      default: false,
      className: 'text-base text-muted-foreground',
      render: (cart) => <AgentUserAgentCell value={cart.agent_user_agent} />,
    },
    {
      key: 'currency',
      label: i18n.t('admin.fields.currency.label'),
      sortable: true,
      filterable: true,
      filterType: 'currency',
      default: false,
      render: (cart) => <CurrencyLabel code={cart.currency} />,
    },
    {
      key: 'market',
      label: i18n.t('admin.fields.order.market.label'),
      filterable: true,
      filterType: 'resource',
      filterResource: marketAutocompleteProps(),
      ransackAttribute: 'market_id',
      expand: 'market',
      default: false,
      className: 'text-base text-muted-foreground',
      render: (cart) => cart.market?.name ?? '—',
    },
    {
      key: 'locale',
      label: i18n.t('admin.fields.order.locale.label'),
      sortable: true,
      filterable: true,
      filterType: 'locale',
      default: false,
      className: 'text-base text-muted-foreground',
      render: (cart) => (cart.locale ? <LocaleLabel code={cart.locale} /> : '—'),
    },
    {
      key: 'seller',
      label: i18n.t('admin.fields.order.seller.label'),
      filterable: true,
      filterType: 'resource',
      filterResource: sellerAutocompleteProps('carts-table-seller-filter'),
      ransackAttribute: 'line_items_seller_id',
      displayable: false,
    },
    {
      key: 'first_name',
      label: i18n.t('admin.fields.first_name.label'),
      filterable: true,
      displayable: false,
      ransackAttribute: 'bill_address_first_name',
    },
    {
      key: 'last_name',
      label: i18n.t('admin.fields.last_name.label'),
      filterable: true,
      displayable: false,
      ransackAttribute: 'bill_address_last_name',
    },
    {
      key: 'sku',
      label: i18n.t('admin.orders.columns.sku'),
      filterable: true,
      displayable: false,
      ransackAttribute: 'line_items_variant_sku',
    },
  ],
})
