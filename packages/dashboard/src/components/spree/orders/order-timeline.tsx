import type { Order } from '@spree/admin-sdk'
import { Subject } from '@spree/dashboard-core'
import { Button, Card } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { useRequestedOrderChange, useSettleOrderChange } from '../../../hooks/use-order'
import { OrderChangeActions } from '../../../timeline/default'
import { ActivityTimeline } from '../activity-timeline'
import { ActorLabel } from '../actor-label'

/**
 * A placed order's timeline. A change still waiting to be applied sits on top,
 * since it has not happened yet.
 */
export function OrderTimeline({ order }: { order: Order }) {
  return (
    <ActivityTimeline
      subjectType="order"
      subject={order}
      permission={Subject.Order}
      startKind="order.placed"
    >
      <RequestedChange order={order} />
    </ActivityTimeline>
  )
}

function RequestedChange({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { data: change } = useRequestedOrderChange(order.id)
  const settle = useSettleOrderChange(order.id)
  if (!change) return null

  return (
    <Card
      className="flex flex-col gap-2 border-dashed p-3 text-base"
      data-testid="requested-order-change"
    >
      <div>
        <p className="font-medium">{t('admin.orders.detail.timeline.change_requested')}</p>
        {change.requested_by && (
          <p className="text-muted-foreground text-sm">
            <ActorLabel actor={change.requested_by} />
          </p>
        )}
      </div>
      <OrderChangeActions change={change} order={order} />
      <div className="flex gap-2">
        <Button
          size="sm"
          disabled={settle.isPending}
          onClick={() => settle.mutate({ id: change.id, action: 'confirm' })}
        >
          {t('admin.orders.detail.timeline.apply_change')}
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={settle.isPending}
          onClick={() => settle.mutate({ id: change.id, action: 'cancel' })}
        >
          {t('admin.orders.detail.timeline.discard_change')}
        </Button>
      </div>
    </Card>
  )
}
