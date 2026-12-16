import {
  formatStoreDateTime,
  OrderDocumentsCard,
  PageHeader,
  Slot,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import { DropdownMenuItem, ResourceLayout, StatusBadge } from '@spree/dashboard-ui'
import { XCircleIcon } from '@spree/dashboard-ui/icons'
import { useParams } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { CenteredMessage } from '../components/centered-message'
import { CheckoutDetailsCard } from '../components/orders/checkout-details-card'
import { FulfillmentsCard } from '../components/orders/fulfillments-card'
import { OrderCancelDialog } from '../components/orders/order-cancel-dialog'
import { OrderCustomerCard, OrderSummaryCard } from '../components/orders/order-cards'
import { OrderEarningsCard } from '../components/orders/order-earnings-card'
import { InternalNoteCard, SpecialInstructionsCard } from '../components/orders/order-notes-cards'
import { OrderPaymentCard } from '../components/orders/order-payment-card'
import { ClaimsCard, ExchangesCard } from '../components/orders/post-sale-cards'
import { ReturnsCard } from '../components/orders/returns-card'
import { RetryableError } from '../components/retryable-error'
import { useOrder } from '../hooks/use-order'
import { useStoreTimezone } from '../hooks/use-store-timezone'

/**
 * One order, as the seller needs it to pack, post, and put right.
 *
 * Laid out like the operator's order page — parcels and post-sale on the
 * left, who and what on the right — minus the marketplace's own surfaces:
 * the payment the customer made, the tax and discount breakdown, and the
 * operator's bookkeeping all belong to whoever runs the marketplace.
 */
export function OrderPage() {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { orderId } = useParams({ from: '/_authenticated/$sellerId/orders/$orderId' })
  const timezone = useStoreTimezone()
  const [canceling, setCanceling] = useState(false)

  const { data: order, isLoading, isError, refetch } = useOrder(orderId)

  if (isLoading) return <CenteredMessage>{t('common.loading')}</CenteredMessage>
  if (isError) return <RetryableError onRetry={() => refetch()} />
  if (!order) return <CenteredMessage>{t('orders.not_found')}</CenteredMessage>

  // Nothing can come back from an order that never went out, so the post-sale
  // cards would only render empty with a disabled button.
  const placed = !!order.completed_at
  // Only a placed order can be cancelled — offering it on a draft gives the
  // seller an action the backend always refuses.
  const cancelable =
    placed && order.status !== 'canceled' && permissions.can('update', Subject.Order)

  return (
    <>
      {canceling && <OrderCancelDialog orderId={orderId} onClose={() => setCanceling(false)} />}
      <ResourceLayout
        header={
          // Cancel sits in the menu's destructive group rather than beside the
          // title: it is easy to hit by mistake there, and this is where the
          // operator dashboard puts the same action.
          <PageHeader
            title={order.number}
            backTo="orders"
            subtitle={
              order.completed_at ? formatStoreDateTime(order.completed_at, timezone) : undefined
            }
            badges={
              <>
                {order.fulfillment_status && (
                  <StatusBadge
                    status={order.fulfillment_status}
                    label={t(`orders.fulfillment_statuses.${order.fulfillment_status}`, {
                      defaultValue: order.fulfillment_status,
                    })}
                  />
                )}
                {order.payment_status && (
                  <StatusBadge
                    status={order.payment_status}
                    label={t(`orders.payment_statuses.${order.payment_status}`, {
                      defaultValue: order.payment_status,
                    })}
                  />
                )}
              </>
            }
            resource={order}
            endpoint={`/api/v3/seller/orders/${order.id}`}
            destructiveItems={
              cancelable ? (
                <DropdownMenuItem variant="destructive" onClick={() => setCanceling(true)}>
                  <XCircleIcon className="size-4" />
                  {t('admin.pages.orders.detail.actions.cancel')}
                </DropdownMenuItem>
              ) : undefined
            }
          />
        }
        main={
          <>
            <FulfillmentsCard order={order} />
            {placed && (
              <>
                <ReturnsCard order={order} />
                <ExchangesCard order={order} />
                <ClaimsCard order={order} />
              </>
            )}
            <OrderSummaryCard order={order} />
            {placed && (
              <>
                <OrderPaymentCard order={order} />
                <OrderDocumentsCard
                  orderId={order.id}
                  currency={order.currency}
                  canEdit={permissions.can('update', Subject.Order)}
                />
                {permissions.can('read', 'seller_earnings') && <OrderEarningsCard order={order} />}
              </>
            )}
          </>
        }
        sidebar={
          <>
            <OrderCustomerCard order={order} />
            <SpecialInstructionsCard order={order} />
            <CheckoutDetailsCard order={order} />
            <InternalNoteCard order={order} />
            <Slot name="seller.order.form_sidebar" context={{ order }} />
          </>
        }
      />
    </>
  )
}
