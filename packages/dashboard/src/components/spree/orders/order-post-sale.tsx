import type { Order } from '@spree/admin-sdk'
import { Button } from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderClaims, useOrderExchanges } from '../../../hooks/use-post-sale'
import { useOrderReturns } from '../../../hooks/use-returns'
import { OrderClaimsCard, OrderExchangesCard } from '../order-post-sale-cards'
import { OrderReturnsCard } from '../order-returns-card'
import { fulfilledUnits } from '../post-sale-create-dialogs'

type PostSaleKind = 'returns' | 'exchanges' | 'claims'

/**
 * What came back from an order. Returns, exchanges and claims each have a
 * section once the order has one; until then they are only an action.
 */
export function OrderPostSale({ order }: { order: Order }) {
  const { t } = useTranslation()
  const [creating, setCreating] = useState<PostSaleKind | null>(null)
  const queries = {
    returns: useOrderReturns(order.id),
    exchanges: useOrderExchanges(order.id),
    claims: useOrderClaims(order.id),
  }

  // Goods come back only once they have gone out; a claim is about what was
  // ordered, so it never depends on anything shipping.
  const allowed: Record<PostSaleKind, boolean> = {
    returns: fulfilledUnits(order).length > 0,
    exchanges: fulfilledUnits(order).length > 0,
    claims: (order.items ?? []).length > 0,
  }
  const offered = (['returns', 'exchanges', 'claims'] as const).filter(
    (kind) => allowed[kind] && queries[kind].data?.data.length === 0,
  )

  const dialog = (kind: PostSaleKind) => ({
    creating: creating === kind,
    // A dialog that closes late, once its record is saved, must not close another.
    onCreatingChange: (open: boolean) =>
      setCreating((current) => (open ? kind : current === kind ? null : current)),
  })

  return (
    <>
      <OrderReturnsCard order={order} {...dialog('returns')} />
      <OrderExchangesCard order={order} {...dialog('exchanges')} />
      <OrderClaimsCard order={order} {...dialog('claims')} />
      {offered.length > 0 && (
        <div data-testid="order-post-sale-actions" className="-ml-2 flex flex-wrap gap-1">
          {offered.map((kind) => (
            <Button
              key={kind}
              type="button"
              variant="ghost"
              size="sm"
              onClick={() => setCreating(kind)}
            >
              <PlusIcon className="size-4" />
              {t(`admin.pages.orders.detail.${kind}.actions.create`)}
            </Button>
          ))}
        </div>
      )}
    </>
  )
}
