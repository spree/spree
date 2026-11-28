import type { Order, OrderChange, OrderChangeAction } from '@spree/admin-sdk'
import {
  type ActivityKind,
  type ActivityProps,
  activityRegistry,
  Can,
  formatAmount,
  Subject,
  useAuth,
  useMoneyLocale,
} from '@spree/dashboard-core'
import {
  Button,
  CardBrandIcon,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
  ExternalLink,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanIcon,
  CircleCheckIcon,
  CreditCardIcon,
  EllipsisVerticalIcon,
  MessageSquareIcon,
  PackageCheckIcon,
  PencilIcon,
  RotateCcwIcon,
  ShoppingCartIcon,
  Trash2Icon,
  TruckIcon,
} from '@spree/dashboard-ui/icons'
import type { TFunction } from 'i18next'
import type { ComponentType } from 'react'
import { useTranslation } from 'react-i18next'
import { ActorLabel } from '../components/spree/actor-label'
import { useDeleteOrderComment } from '../hooks/use-order'
import { variantLabel } from '../lib/variant-label'

/**
 * The timeline entries Spree records itself. Each sentence comes from
 * `admin.orders.detail.timeline.kinds.<kind>`, filled from the entry's details.
 */

function detail(activity: ActivityProps['activity'], key: string): string {
  const value = activity.details?.[key]
  return value == null ? '' : String(value)
}

function KindSummary({ activity, order }: ActivityProps) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const money = (key: string) => {
    const value = detail(activity, key)
    return value ? formatAmount(value, order.currency, moneyLocale) : ''
  }
  const brand = detail(activity, 'brand')
  const last4 = detail(activity, 'last4')
  const method = detail(activity, 'payment_method')
  const tracking = detail(activity, 'tracking')
  const trackingUrl = detail(activity, 'tracking_url')
  const sentence = t(`admin.orders.detail.timeline.kinds.${activity.kind.replaceAll('.', '_')}`, {
    amount: money('amount'),
    total: money('total'),
    number: detail(activity, 'number'),
    defaultValue: activity.kind,
  })

  return (
    <>
      {sentence}
      {last4 ? (
        <>
          {' · '}
          <span className="inline-flex items-center gap-1.5 align-bottom">
            <CardBrandIcon brand={brand} />
            •••• {last4}
          </span>
        </>
      ) : (
        method && ` · ${method}`
      )}
      {tracking && (
        <>
          {' · '}
          {trackingUrl ? <ExternalLink href={trackingUrl}>{tracking}</ExternalLink> : tracking}
        </>
      )}
    </>
  )
}

/** Who wrote a comment and what it says; its author can delete it. */
function CommentSummary({ activity, order }: ActivityProps) {
  const { t } = useTranslation()
  const { user } = useAuth()
  const confirm = useConfirm()
  const deleteComment = useDeleteOrderComment(order.id)
  const ownComment = !!user && activity.actor_id === user.id

  async function handleDelete() {
    const confirmed = await confirm({
      message: t('admin.orders.detail.timeline.delete_comment_confirm'),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (confirmed) deleteComment.mutate(activity.id)
  }

  return (
    <div className="flex flex-col gap-1.5">
      <div className="flex items-center justify-between gap-2">
        {activity.actor && (
          <span className="font-medium">
            <ActorLabel actor={activity.actor} />
          </span>
        )}
        {ownComment && (
          <Can I="update" a={Subject.Order}>
            <DropdownMenu>
              <DropdownMenuTrigger asChild>
                <Button variant="ghost" size="icon-xs" className="-my-1 ml-auto">
                  <EllipsisVerticalIcon className="size-4" />
                  <span className="sr-only">{t('admin.actions.actions_menu')}</span>
                </Button>
              </DropdownMenuTrigger>
              <DropdownMenuContent align="end">
                <DropdownMenuItem
                  variant="destructive"
                  disabled={deleteComment.isPending}
                  onClick={handleDelete}
                >
                  <Trash2Icon className="size-4" />
                  {t('admin.orders.detail.timeline.delete_comment')}
                </DropdownMenuItem>
              </DropdownMenuContent>
            </DropdownMenu>
          </Can>
        )}
      </div>
      <p className="whitespace-pre-wrap rounded-lg border bg-card px-3 py-2">{activity.body}</p>
    </div>
  )
}

/** What a change does, line by line. */
export function OrderChangeActions({ change, order }: { change: OrderChange; order: Order }) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()

  return (
    <ul className="flex flex-col gap-0.5 text-muted-foreground">
      {change.actions.map((action) => (
        <li key={action.id}>{describeAction(action, order.currency, moneyLocale, t)}</li>
      ))}
    </ul>
  )
}

/** What an order change did, line by line, and how it moved the total. */
function OrderChangeDetails({ activity, order }: ActivityProps) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const change = activity.order_change
  if (!change) return null

  return (
    <div className="flex flex-col gap-0.5 text-muted-foreground">
      <OrderChangeActions change={change} order={order} />
      {change.previous_total && change.new_total && change.previous_total !== change.new_total && (
        <p>
          {t('admin.orders.detail.timeline.total_moved', {
            previous: formatAmount(change.previous_total, order.currency, moneyLocale),
            next: formatAmount(change.new_total, order.currency, moneyLocale),
          })}
        </p>
      )}
    </div>
  )
}

function PaymentDetails({ activity }: ActivityProps) {
  const { t } = useTranslation()
  const transactionId = detail(activity, 'transaction_id')
  if (!transactionId) return null

  return (
    <p className="text-muted-foreground">
      {t('admin.orders.detail.timeline.transaction', { id: transactionId })}
    </p>
  )
}

function describeAction(
  action: OrderChangeAction,
  currency: string,
  moneyLocale: string,
  t: TFunction,
): string {
  const name =
    variantLabel(action.variant, null) || t('admin.orders.detail.order_changes.unknown_item')
  const value =
    action.value_type === 'percent'
      ? `${action.value}%`
      : formatAmount(action.value, currency, moneyLocale)

  // A discount edit can rename it, re-amount it, or both.
  const kind =
    action.kind === 'update_discount'
      ? action.label && action.amount
        ? 'update_discount'
        : action.label
          ? 'update_discount_label'
          : 'update_discount_amount'
      : action.kind

  return t(`admin.orders.detail.order_changes.actions.${kind}`, {
    name,
    quantity: action.quantity,
    label: action.label ?? '',
    value,
    amount: formatAmount(action.amount, currency, moneyLocale),
    // An extension's own kind has no copy here, so it is named as sent.
    defaultValue: action.kind,
  })
}

function group(
  icon: ComponentType<{ className?: string }>,
  names: string[],
  details?: Pick<ActivityKind, 'Details' | 'hasDetails'>,
): ActivityKind[] {
  return names.map((kind) => ({ kind, icon, Summary: KindSummary, ...details }))
}

const paymentDetails = {
  Details: PaymentDetails,
  hasDetails: (activity: ActivityProps['activity']) => !!detail(activity, 'transaction_id'),
}
const changeDetails = {
  Details: OrderChangeDetails,
  hasDetails: (activity: ActivityProps['activity']) => !!activity.order_change,
}

const kinds: ActivityKind[] = [
  { kind: 'comment', icon: MessageSquareIcon, Summary: CommentSummary, namesActor: true },
  ...group(ShoppingCartIcon, ['order.placed']),
  ...group(CircleCheckIcon, ['order.approved']),
  ...group(BanIcon, ['order.canceled']),
  ...group(
    CreditCardIcon,
    ['payment.completed', 'payment.capture_failed', 'payment.voided', 'payment.void_failed'],
    paymentDetails,
  ),
  ...group(
    RotateCcwIcon,
    ['payment.refunded', 'refund.requested', 'refund.failed'],
    paymentDetails,
  ),
  ...group(TruckIcon, ['fulfillment.fulfilled', 'fulfillment.canceled']),
  ...group(PackageCheckIcon, ['fulfillment.delivered']),
  ...group(
    PencilIcon,
    ['order_change.requested', 'order_change.confirmed', 'order_change.canceled'],
    changeDetails,
  ),
  ...group(
    RotateCcwIcon,
    [
      'return.requested',
      'return.approved',
      'return.received',
      'return.refunded',
      'return.canceled',
      'exchange.requested',
      'exchange.approved',
      'exchange.received',
      'exchange.fulfilled',
      'exchange.canceled',
      'claim.opened',
      'claim.approved',
      'claim.resolved',
      'claim.denied',
      'claim.canceled',
    ],
    changeDetails,
  ),
]

for (const kind of kinds) activityRegistry.register(kind)
