import { Button } from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import type { Order } from '@spree/seller-sdk'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderClaims, useOrderReturns } from '../../hooks/use-post-sale'
import { ClaimsCard, ExchangesCard } from './post-sale-cards'
import { fulfilledUnits } from './post-sale-create-dialogs'
import { ReturnsCard } from './returns-card'

type PostSaleKind = 'returns' | 'claims'

/**
 * What came back from an order. Returns, exchanges and claims each have a
 * section once the order has one; until then they are only an action. A
 * seller works an exchange but never opens one.
 */
export function OrderPostSale({ order }: { order: Order }) {
  const { t } = useTranslation()
  const [creating, setCreating] = useState<PostSaleKind | null>(null)
  const returns = useOrderReturns(order.id)
  const claims = useOrderClaims(order.id)

  // Goods come back only once they have gone out; a claim is about what was
  // ordered, so it never depends on anything shipping.
  const offered: PostSaleKind[] = []
  if (returns.data?.data.length === 0 && fulfilledUnits(order).length > 0) offered.push('returns')
  if (claims.data?.data.length === 0 && (order.items ?? []).length > 0) offered.push('claims')

  const dialog = (kind: PostSaleKind) => ({
    creating: creating === kind,
    // A dialog that closes late, once its record is saved, must not close another.
    onCreatingChange: (open: boolean) =>
      setCreating((current) => (open ? kind : current === kind ? null : current)),
  })

  return (
    <>
      <ReturnsCard order={order} {...dialog('returns')} />
      <ExchangesCard order={order} />
      <ClaimsCard order={order} {...dialog('claims')} />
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
              {t(`orders.post_sale.${kind}.create`)}
            </Button>
          ))}
        </div>
      )}
    </>
  )
}
