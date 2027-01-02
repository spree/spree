import type { Order } from '@spree/admin-sdk'
import { Money } from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  ProductIdentity,
  RelativeTime,
  StatusBadge,
} from '@spree/dashboard-ui'
import { InboxIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'

export function CustomerLastOrderCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.customers.detail.last_order_placed')}</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        <ul className="divide-y divide-border-subtle">
          <li>
            <Item className="relative flex-nowrap gap-3 rounded-none border-0 px-5 py-3.5 has-[a:hover]:bg-transparent">
              <ItemMedia className="flex size-10 shrink-0 items-center justify-center rounded-xl border border-border-card bg-muted text-muted-foreground [&_svg]:size-4">
                <InboxIcon />
              </ItemMedia>
              <ItemContent className="min-w-0">
                <ItemTitle className="flex-wrap">
                  {/* Stretched over the row, so the whole of it opens the order. */}
                  <Link
                    to={'/$storeId/orders/$orderId' as string}
                    params={{ orderId: order.id }}
                    className="text-foreground no-underline after:absolute after:inset-0"
                  >
                    #{order.number}
                  </Link>
                  {order.payment_status && <StatusBadge status={order.payment_status} />}
                  {order.fulfillment_status && <StatusBadge status={order.fulfillment_status} />}
                </ItemTitle>
                {order.completed_at && (
                  <ItemDescription>
                    <RelativeTime iso={order.completed_at} />
                  </ItemDescription>
                )}
              </ItemContent>
              <ItemActions className="shrink-0 font-semibold tabular-nums">
                <Money amount={order.total} currency={order.currency} />
              </ItemActions>
            </Item>
          </li>
          {order.items?.slice(0, 5).map((item) => (
            <li key={item.id}>
              <Item className="flex-nowrap gap-3 rounded-none border-0 px-5 py-3.5">
                <ProductIdentity
                  name={item.name}
                  subtitle={item.options_text}
                  thumbnailUrl={item.thumbnail_url}
                  className="flex-1"
                />
                <ItemActions className="shrink-0 gap-4 tabular-nums">
                  <span className="text-muted-foreground">×{item.quantity}</span>
                  <span className="font-medium">
                    <Money amount={item.total} currency={item.currency} />
                  </span>
                </ItemActions>
              </Item>
            </li>
          ))}
        </ul>
      </CardContent>
    </Card>
  )
}
