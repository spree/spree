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
  Item,
  ItemActions,
  ItemContent,
  ItemMedia,
  ItemTitle,
  RelativeTime,
  Textarea,
  useConfirm,
} from '@spree/dashboard-ui'
import { EllipsisVerticalIcon, PencilIcon, Trash2Icon } from '@spree/dashboard-ui/icons'
import type { TFunction } from 'i18next'
import { type FormEvent, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { ActorAvatar, ActorLabel } from '../components/spree/actor-label'
import { useDeleteOrderComment, useUpdateOrderComment } from '../hooks/use-order'
import { variantLabel } from '../lib/variant-label'

/**
 * The timeline entries Spree records itself. Each sentence comes from
 * `admin.orders.detail.timeline.kinds.<kind>`, filled from the entry's details.
 */

function detail(activity: ActivityProps['activity'], key: string): string {
  const value = activity.details?.[key]
  return value == null ? '' : String(value)
}

function KindSummary({ activity, subject: order }: ActivityProps<Order>) {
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

/**
 * A staff comment, as a card across the rail: who wrote it and when, and what
 * it says. Its author can edit it for a few minutes after posting, and delete
 * it at any time.
 */
function CommentCard({ activity, subject: order }: ActivityProps<Order>) {
  const { t } = useTranslation()
  const { user } = useAuth()
  const confirm = useConfirm()
  const updateComment = useUpdateOrderComment(order.id)
  const deleteComment = useDeleteOrderComment(order.id)
  const [draft, setDraft] = useState<string | null>(null)
  const ownComment = !!user && activity.actor_id === user.id
  const editable = !!activity.editable_until && Date.now() < Date.parse(activity.editable_until)

  async function handleDelete() {
    const confirmed = await confirm({
      message: t('admin.orders.detail.timeline.delete_comment_confirm'),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (confirmed) deleteComment.mutate(activity.id)
  }

  function handleSave(event: FormEvent) {
    event.preventDefault()
    if (!draft?.trim()) return
    updateComment.mutate({ id: activity.id, body: draft }, { onSuccess: () => setDraft(null) })
  }

  return (
    <Item variant="outline" className="items-start">
      <ItemMedia>
        <ActorAvatar actor={activity.actor} />
      </ItemMedia>
      <ItemContent className="min-w-0">
        <ItemTitle className="flex-wrap gap-x-2 gap-y-0">
          <ActorLabel actor={activity.actor} />
          <span className="font-normal text-muted-foreground">
            <RelativeTime iso={activity.created_at} />
            {activity.edited_at && ` · ${t('admin.orders.detail.timeline.edited')}`}
          </span>
        </ItemTitle>
        {draft === null ? (
          <p className="whitespace-pre-wrap break-words">{activity.body}</p>
        ) : (
          <form onSubmit={handleSave} className="flex flex-col gap-2">
            <Textarea
              value={draft}
              onChange={(event) => setDraft(event.target.value)}
              aria-label={t('admin.orders.detail.timeline.edit_comment')}
              rows={2}
              autoFocus
            />
            <div className="flex justify-end gap-2">
              <Button type="button" variant="outline" size="sm" onClick={() => setDraft(null)}>
                {t('admin.actions.cancel')}
              </Button>
              <Button type="submit" size="sm" disabled={!draft.trim() || updateComment.isPending}>
                {updateComment.isPending ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </div>
          </form>
        )}
      </ItemContent>
      {ownComment && draft === null && (
        <Can I="update" a={Subject.Order}>
          <ItemActions>
            <DropdownMenu>
              <DropdownMenuTrigger asChild>
                <Button variant="ghost" size="icon-xs">
                  <EllipsisVerticalIcon className="size-4" />
                  <span className="sr-only">{t('admin.actions.actions_menu')}</span>
                </Button>
              </DropdownMenuTrigger>
              <DropdownMenuContent align="end">
                {editable && (
                  <DropdownMenuItem onClick={() => setDraft(activity.body ?? '')}>
                    <PencilIcon className="size-4" />
                    {t('admin.orders.detail.timeline.edit_comment')}
                  </DropdownMenuItem>
                )}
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
          </ItemActions>
        </Can>
      )}
    </Item>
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
function OrderChangeDetails({ activity, subject: order }: ActivityProps<Order>) {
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

function PaymentDetails({ activity }: ActivityProps<Order>) {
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
  names: string[],
  details?: Pick<ActivityKind<Order>, 'Details' | 'hasDetails'>,
): ActivityKind<Order>[] {
  return names.map((kind) => ({ kind, Summary: KindSummary, ...details }))
}

const paymentDetails = {
  Details: PaymentDetails,
  hasDetails: (activity: ActivityProps['activity']) => !!detail(activity, 'transaction_id'),
}
const changeDetails = {
  Details: OrderChangeDetails,
  hasDetails: (activity: ActivityProps['activity']) => !!activity.order_change,
}

const kinds: ActivityKind<Order>[] = [
  { kind: 'comment', Summary: CommentCard, card: true, namesActor: true },
  ...group([
    'order.placed',
    'order.approved',
    'order.canceled',
    'fulfillment.fulfilled',
    'fulfillment.canceled',
    'fulfillment.delivered',
  ]),
  ...group(
    [
      'payment.completed',
      'payment.capture_failed',
      'payment.voided',
      'payment.void_failed',
      'payment.refunded',
      'refund.requested',
      'refund.failed',
    ],
    paymentDetails,
  ),
  ...group(
    [
      'order_change.requested',
      'order_change.confirmed',
      'order_change.canceled',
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
