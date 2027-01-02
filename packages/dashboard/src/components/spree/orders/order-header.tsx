import { isOrderGroup, type Order } from '@spree/admin-sdk'
import {
  adminClient,
  Can,
  GONE_STATUSES,
  Money,
  PageHeader,
  Subject,
  useResourceMutation,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  DropdownMenuItem,
  RelativeTime,
  StatusBadge,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanknoteIcon,
  CheckCircleIcon,
  MailIcon,
  PencilIcon,
  ShieldCheckIcon,
  Trash2Icon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import { Link, useNavigate } from '@tanstack/react-router'
import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { orderQueryKey, useDeleteOrder } from '../../../hooks/use-order'
import { useOrderGroup } from '../../../hooks/use-seller-ledger'
import { orderGroupSearch } from '../../../lib/order-group-search'
import { translatedLabel } from '../../../lib/translated-label'
import { OrderCancelDialog } from './order-cancel-dialog'

/** Payments this order can capture itself; a grouped payment belongs to the whole checkout. */
function capturablePayments(order: Order) {
  if (order.order_group_id) return []
  return (order.payments ?? []).filter((payment) => payment.can_capture)
}

/** Whether the header already carries the page's one primary action. */
export function headerHasPrimaryAction(order: Order): boolean {
  return order.status === 'draft' || capturablePayments(order).length === 1
}

export function OrderHeader({ order }: { order: Order }) {
  const { t } = useTranslation()
  const orderId = order.id
  const { storeId, timezone } = useStore()
  const confirm = useConfirm()
  const navigate = useNavigate()
  const [cancelOpen, setCancelOpen] = useState(false)
  const deleteOrder = useDeleteOrder()

  const backFallback = order.completed_at ? 'orders' : 'orders/drafts'

  const completeMutation = useResourceMutation({
    mutationFn: () => adminClient.orders.complete(orderId),
    invalidate: [orderQueryKey(orderId)],
    // Announced here instead, because what to say depends on whether the order
    // divided.
    successMessage: false,
    errorMessage: t('admin.orders.detail.errors.complete_failed'),
    showValidationErrors: true,
    onSuccess: (result) => {
      if (!isOrderGroup(result)) {
        toastManager.add({ type: 'success', title: t('admin.orders.detail.messages.completed') })
        return
      }

      toastManager.add({
        type: 'success',
        // The orders it produced, not seller_count — a basket mixing the
        // operator's own goods with a seller's makes two orders and names one
        // seller.
        title: t('admin.orders.detail.messages.completed_as_group', {
          count: result.orders.length,
        }),
      })
      // The order divided into one per seller, so this page now shows only
      // part of what was completed. Replaced rather than pushed: going back
      // would land on that same partial view.
      navigate({
        to: '/$storeId/orders',
        params: { storeId },
        search: orderGroupSearch(result.id),
        replace: true,
      })
    },
  })
  const approveMutation = useResourceMutation({
    mutationFn: () => adminClient.orders.approve(orderId),
    invalidate: [orderQueryKey(orderId)],
    successMessage: t('admin.orders.detail.messages.approved'),
    errorMessage: t('admin.orders.detail.errors.approve_failed'),
  })
  // The next step on most placed orders: taking money already authorized.
  const capturable = capturablePayments(order)
  const captureMutation = useResourceMutation({
    mutationFn: (paymentId: string) => adminClient.orders.payments.capture(orderId, paymentId, {}),
    invalidate: [orderQueryKey(orderId)],
    successMessage: t('admin.orders.detail.messages.captured'),
    showValidationErrors: true,
  })
  // A grouped order's confirmation is the purchase's, sent to the group's email.
  const {
    data: orderGroup,
    isLoading: orderGroupLoading,
    refetch: refetchOrderGroup,
  } = useOrderGroup(order.order_group_id)

  // Bumped whenever this header shows another order or unmounts. A resend
  // started before that (a retried group load, an open prompt) is stale, even
  // after coming back to the same order, and must not prompt or send.
  const visit = useRef(0)
  // biome-ignore lint/correctness/useExhaustiveDependencies: a new orderId is what starts a new visit
  useEffect(() => {
    visit.current += 1
    return () => {
      visit.current += 1
    }
  }, [orderId])

  // A failed group load is retried on click, so the resend never stays stuck.
  async function resendConfirmation() {
    const started = visit.current
    let recipient = order.order_group_id ? orderGroup?.email : order.email
    if (!recipient && order.order_group_id) {
      recipient = (await refetchOrderGroup()).data?.email
      if (visit.current !== started) return
    }
    if (!recipient) {
      toastManager.add({
        type: 'error',
        title: t('admin.orders.detail.errors.confirmation_send_failed'),
      })
      return
    }
    if (
      await confirm({
        title: t('admin.orders.detail.confirm.resend_confirmation_title', { email: recipient }),
        message: t('admin.orders.detail.confirm.resend_confirmation_message'),
        confirmLabel: t('admin.actions.send'),
      })
    ) {
      // The prompt outlives a back navigation; never send for an order it did not name.
      if (visit.current !== started) return
      resendMutation.mutate(undefined)
    }
  }
  const resendMutation = useResourceMutation({
    mutationFn: () => adminClient.orders.resendConfirmation(orderId, {}),
    successMessage: t('admin.orders.detail.messages.confirmation_sent'),
    errorMessage: t('admin.orders.detail.errors.confirmation_send_failed'),
  })

  // A canceled order whose fulfillments are canceled too would say it twice.
  const showsOrderStatus =
    order.status === 'draft' ||
    (order.status === 'canceled' && order.fulfillment_status !== 'canceled')
  const badges = (
    <>
      {showsOrderStatus && (
        <StatusBadge
          status={order.status}
          label={translatedLabel('admin.orders.statuses', order.status)}
        />
      )}
      {order.payment_status && (
        <StatusBadge
          status={order.payment_status}
          label={translatedLabel('admin.orders.payment_statuses', order.payment_status)}
        />
      )}
      {order.fulfillment_status && (
        <StatusBadge
          status={order.fulfillment_status}
          label={translatedLabel('admin.orders.fulfillment_statuses', order.fulfillment_status)}
        />
      )}
    </>
  )

  const subtitle = order.completed_at ? (
    <RelativeTime
      iso={order.completed_at}
      prefix={t('admin.orders.detail.placed_prefix')}
      timezone={timezone}
    />
  ) : undefined

  const dropdownItems = (
    <>
      {order.considered_risky && !order.approved_at && (
        <DropdownMenuItem
          onClick={async () => {
            if (
              await confirm({
                title: t('admin.pages.orders.detail.dialogs.approve_title'),
                message: t('admin.orders.detail.confirm.approve_message'),
                confirmLabel: t('admin.pages.orders.detail.actions.approve'),
              })
            ) {
              approveMutation.mutate(undefined)
            }
          }}
          disabled={approveMutation.isPending}
        >
          <ShieldCheckIcon className="size-4" />
          {t('admin.pages.orders.detail.actions.approve')}
        </DropdownMenuItem>
      )}
      {order.completed_at && (
        <DropdownMenuItem
          onClick={resendConfirmation}
          disabled={resendMutation.isPending || orderGroupLoading}
        >
          <MailIcon className="size-4" />
          {t('admin.orders.detail.dropdown.resend_confirmation')}
        </DropdownMenuItem>
      )}
    </>
  )

  async function handleDelete() {
    const ok = await confirm({
      title: t('admin.orders.detail.confirm.delete_title'),
      message: t('admin.orders.detail.confirm.delete_message', { number: order.number }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return

    const deleted = await deleteOrder
      .mutateAsync(orderId)
      .then(() => true)
      .catch(() => false)
    if (!deleted) return

    navigate({ to: '/$storeId/orders/drafts', params: { storeId } })
  }

  const destructiveItems = (
    <>
      {/* Cancelling is for an order the customer has placed — it settles
          payments and stands the order down. A draft was never placed, so
          there is nothing to stand down: it is simply thrown away. */}
      {order.status === 'draft' ? (
        <Can I="destroy" a={Subject.Order}>
          <DropdownMenuItem
            variant="destructive"
            onClick={handleDelete}
            disabled={deleteOrder.isPending}
          >
            <Trash2Icon className="size-4" />
            {t('admin.actions.delete')}
          </DropdownMenuItem>
        </Can>
      ) : (
        order.status !== 'canceled' && (
          <DropdownMenuItem variant="destructive" onClick={() => setCancelOpen(true)}>
            <XCircleIcon className="size-4" />
            {t('admin.pages.orders.detail.actions.cancel')}
          </DropdownMenuItem>
        )
      )}
    </>
  )

  return (
    <>
      {cancelOpen && <OrderCancelDialog orderId={orderId} onClose={() => setCancelOpen(false)} />}
      <PageHeader
        title={t('admin.orders.detail.title', { number: order.number })}
        subtitle={subtitle}
        backTo={backFallback}
        badges={badges}
        actions={
          <>
            {/* Fully fulfilled means every unit has shipped, so there is
              nothing left an edit could lawfully change. A placed order
              without its fulfillments cannot say which units shipped. */}
            {!GONE_STATUSES.includes(order.fulfillment_status ?? '') &&
              (!order.completed_at || order.fulfillments) && (
                <Button variant="outline" asChild>
                  <Link to="/$storeId/orders/$orderId/edit" params={{ storeId, orderId }}>
                    <PencilIcon className="size-4" />
                    {t('admin.orders.edit.action_label')}
                  </Link>
                </Button>
              )}

            {capturable.length === 1 && (
              <Button
                onClick={async () => {
                  if (
                    await confirm({
                      message: t('admin.orders.detail.confirm.capture_message'),
                      confirmLabel: t('admin.pages.orders.detail.actions.capture'),
                    })
                  ) {
                    captureMutation.mutate(capturable[0].id)
                  }
                }}
                disabled={captureMutation.isPending}
              >
                <BanknoteIcon />
                {t('admin.pages.orders.detail.actions.capture')}{' '}
                <Money amount={capturable[0].amount} currency={order.currency} />
              </Button>
            )}

            {order.status === 'draft' && (
              <Button
                onClick={async () => {
                  if (
                    await confirm({
                      message: t('admin.orders.detail.confirm.complete_message'),
                      confirmLabel: t('admin.orders.detail.dropdown.complete_order'),
                    })
                  ) {
                    completeMutation.mutate(undefined)
                  }
                }}
                disabled={completeMutation.isPending}
              >
                <CheckCircleIcon />
                {t('admin.orders.detail.dropdown.complete_order')}
              </Button>
            )}
          </>
        }
        dropdownItems={dropdownItems}
        destructiveItems={destructiveItems}
        resource={{ id: order.id, number: order.number }}
        jsonPreview={{
          title: `Order ${order.number}`,
          fetch: () => adminClient.orders.get(orderId),
          endpoint: `/api/v3/admin/orders/${orderId}`,
        }}
      />
    </>
  )
}
