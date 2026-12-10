import type { Order } from '@spree/admin-sdk'
import { ActivityTimeline, ActorLabel, Subject } from '@spree/dashboard-core'
import { Alert, AlertDescription, AlertTitle, Button } from '@spree/dashboard-ui'
import { TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { useRequestedOrderChange, useSettleOrderChange } from '../../../hooks/use-order'
import { OrderChangeActions } from '../../../timeline/register'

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
    // A standing notice with its own buttons, not an interruption.
    <Alert variant="warning" role="status" data-testid="requested-order-change">
      <TriangleAlertIcon />
      <AlertTitle>{t('admin.orders.detail.timeline.change_requested')}</AlertTitle>
      <AlertDescription className="flex flex-col gap-2">
        {change.requested_by && (
          <div>
            <ActorLabel actor={change.requested_by} />
          </div>
        )}
        <OrderChangeActions change={change} order={order} className="text-current" />
        <div className="flex gap-2 pt-1">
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
      </AlertDescription>
    </Alert>
  )
}
