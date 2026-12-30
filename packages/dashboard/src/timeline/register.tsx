import type { Order, OrderChange, OrderChangeAction } from '@spree/admin-sdk'
import { type CurrencyCode, toCurrencyCode } from '@spree/core'
import {
  type ActivityKind,
  type ActivityProps,
  ActorAvatar,
  ActorLabel,
  activityRegistry,
  Can,
  formatAmount,
  submitOnModEnter,
  useActivityTimeline,
  useAuth,
  useDeleteComment,
  useMoneyLocale,
  useUpdateComment,
} from '@spree/dashboard-core'
import {
  Button,
  cn,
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
  PaymentIcon,
  RelativeTime,
  Textarea,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  CreditCardIcon,
  EllipsisVerticalIcon,
  MailIcon,
  PencilIcon,
  Trash2Icon,
} from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import type { TFunction } from 'i18next'
import { type FormEvent, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { variantLabel } from '../lib/variant-label'

/**
 * The timeline entries Spree records itself. Each sentence comes from
 * `admin.timeline.kinds.<kind>` on an order's timeline and
 * `admin.timeline.customer_kinds.<kind>` on a customer's, filled from the
 * entry's details. Comments look the same on every timeline.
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
  const sentence = t(`admin.timeline.kinds.${activity.kind.replaceAll('.', '_')}`, {
    amount: money('amount'),
    total: money('total'),
    number: detail(activity, 'number'),
    defaultValue: activity.kind,
  })

  const paymentId = detail(activity, 'payment_id')
  // Only a payment the payments card lists can open there.
  const openable =
    !!paymentId &&
    (order.payments?.some((payment) => payment.id === paymentId) ||
      order.payment_splits?.some((split) => split.payment_id === paymentId))
  const source = last4 ? (
    <span className="inline-flex items-center gap-1.5 align-bottom">
      <PaymentIcon name={brand} fallback={<CreditCardIcon />} className="h-4" />
      •••• {last4}
    </span>
  ) : (
    method
  )

  return (
    <>
      {sentence}
      {source && ' · '}
      {source && openable ? (
        // Opens the payment's sheet, as its row in the payments card does.
        <Link
          to={'/$storeId/orders/$orderId' as string}
          params={{ orderId: order.id }}
          search={{ payment: paymentId } as never}
          resetScroll={false}
          data-testid="timeline-payment-link"
          className="-mx-1 rounded-md px-1 py-0.5 transition-colors hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
        >
          {source}
        </Link>
      ) : (
        source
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
 * An email sent to the customer. The entry keeps no address, so the recipient
 * is the order's email as it is now.
 */
function EmailSummary({ activity, subject: order }: ActivityProps<Order>) {
  const { t } = useTranslation()
  const key = `admin.timeline.kinds.${activity.kind.replaceAll('.', '_')}`

  return (
    <>
      {/* A kind with no "resent" sentence of its own, such as the invoice, keeps its "sent" one. */}
      {t(activity.details?.resend ? [`${key}_resent`, key] : key, {
        email: order.email,
        number: detail(activity, 'number'),
        defaultValue: activity.kind,
      })}
    </>
  )
}

/**
 * A staff comment, as a card across the rail: who wrote it and when, and what
 * it says. Its author can edit it for a few minutes after posting, and delete
 * it at any time.
 */
function CommentCard({ activity }: ActivityProps) {
  const { t } = useTranslation()
  const { user } = useAuth()
  const confirm = useConfirm()
  const { subjectType, subjectId, permission } = useActivityTimeline()
  const updateComment = useUpdateComment(subjectType, subjectId)
  const deleteComment = useDeleteComment(subjectType, subjectId)
  const [draft, setDraft] = useState<string | null>(null)
  const ownComment = !!user && activity.actor_id === user.id
  const editable = !!activity.editable_until && Date.now() < Date.parse(activity.editable_until)

  async function handleDelete() {
    const confirmed = await confirm({
      message: t('admin.timeline.delete_comment_confirm'),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (confirmed) deleteComment.mutate(activity.id)
  }

  function handleSave(event: FormEvent) {
    event.preventDefault()
    if (!draft?.trim() || updateComment.isPending) return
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
            {activity.edited_at && ` · ${t('admin.timeline.edited')}`}
          </span>
        </ItemTitle>
        {draft === null ? (
          <p className="whitespace-pre-wrap break-words">{activity.body}</p>
        ) : (
          <form onSubmit={handleSave} className="flex flex-col gap-2">
            <Textarea
              value={draft}
              onChange={(event) => setDraft(event.target.value)}
              onKeyDown={submitOnModEnter}
              aria-label={t('admin.timeline.edit_comment')}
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
        <Can I="update" a={permission}>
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
                    {t('admin.timeline.edit_comment')}
                  </DropdownMenuItem>
                )}
                <DropdownMenuItem
                  variant="destructive"
                  disabled={deleteComment.isPending}
                  onClick={handleDelete}
                >
                  <Trash2Icon className="size-4" />
                  {t('admin.timeline.delete_comment')}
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
export function OrderChangeActions({
  change,
  order,
  className,
}: {
  change: OrderChange
  order: Order
  className?: string
}) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()

  return (
    <ul className={cn('flex flex-col gap-0.5 text-muted-foreground', className)}>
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
          {t('admin.timeline.total_moved', {
            previous: formatAmount(change.previous_total, order.currency, moneyLocale),
            next: formatAmount(change.new_total, order.currency, moneyLocale),
          })}
        </p>
      )}
    </div>
  )
}

function describeAction(
  action: OrderChangeAction,
  currency: CurrencyCode,
  moneyLocale: string,
  t: TFunction,
): string {
  const name =
    variantLabel(action.variant, null) || t('admin.orders.detail.order_changes.unknown_item')
  const value =
    action.value_type === 'percent'
      ? `${action.value}%`
      : formatAmount(action.value, currency, moneyLocale)

  return actionSentences(action)
    .map((sentence) =>
      t(`admin.orders.detail.order_changes.actions.${sentence}`, {
        name,
        quantity: action.quantity,
        label: action.label ?? '',
        value,
        amount: formatAmount(action.amount, currency, moneyLocale),
        fee_kind: action.fee_kind
          ? t(`admin.orders.detail.adjustment_lines.fee_kind_${action.fee_kind}`, {
              defaultValue: action.fee_kind,
            })
          : '',
        // An extension's own kind has no copy here, so it is named as sent.
        defaultValue: action.kind,
      }),
    )
    .join(' · ')
}

/** A discount or fee edit can rename it, re-amount it, or both, and a fee's can change its kind. */
function actionSentences({ kind, label, amount, fee_kind }: OrderChangeAction): string[] {
  // Discounts removed before 6.2 kept no amount.
  if (kind === 'remove_discount' && amount) return ['remove_discount_amount']
  if (kind !== 'update_discount' && kind !== 'update_fee') return [kind]

  const sentences: string[] = []
  const kindChanged = kind === 'update_fee' && !!fee_kind
  // An applied change always names its row, renamed or not, so beside another
  // change the sentence says what the row became rather than that it was renamed.
  if (label && amount) sentences.push(kind)
  else if (label && kindChanged) return ['update_fee_kind_named']
  else if (label) sentences.push(`${kind}_label`)
  else if (amount) sentences.push(`${kind}_amount`)
  if (kindChanged) sentences.push('update_fee_kind')
  return sentences
}

function group(
  names: string[],
  details?: Pick<ActivityKind<Order>, 'Details' | 'hasDetails'>,
): ActivityKind<Order>[] {
  return names.map((kind) => ({ kind, subjectType: 'order', Summary: KindSummary, ...details }))
}

/** A step on a customer's own timeline, naming the order, amount or gift card it concerns. */
function CustomerKindSummary({ activity }: ActivityProps) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const currency = toCurrencyCode(detail(activity, 'currency'))
  const amount = detail(activity, 'amount')
  const total = detail(activity, 'total')
  const orderId = detail(activity, 'order_id')
  const sentence = t(`admin.timeline.customer_kinds.${activity.kind.replaceAll('.', '_')}`, {
    amount: amount && formatAmount(amount, currency, moneyLocale),
    code: detail(activity, 'code').slice(-4),
    defaultValue: activity.kind,
  })

  return (
    <>
      {sentence}
      {orderId && (
        <>
          {' '}
          <Link
            to={'/$storeId/orders/$orderId' as string}
            params={{ orderId }}
            className="rounded-md bg-muted px-1.5 py-0.5 font-medium text-foreground no-underline hover:bg-muted/70"
          >
            #{detail(activity, 'number')}
          </Link>
        </>
      )}
      {total && ` · ${formatAmount(total, currency, moneyLocale)}`}
    </>
  )
}

const customerKinds: ActivityKind[] = [
  'user.created',
  'order.placed',
  'order.canceled',
  'store_credit.created',
  'store_credit.deleted',
  'store_credit.used',
  'store_credit.returned',
  'gift_card.created',
  'gift_card.used',
  'gift_card.returned',
  'gift_card.canceled',
  'customer.anonymized',
].map((kind) => ({ kind, subjectType: 'customer', Summary: CustomerKindSummary }))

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
  ...group([
    'payment.completed',
    'payment.capture_failed',
    'payment.voided',
    'payment.void_failed',
    'payment.refunded',
    'refund.requested',
    'refund.failed',
  ]),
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
  ...[
    'order.confirmation_sent',
    'order.cancellation_sent',
    'order.digital_links_sent',
    'fulfillment.fulfilled_notification_sent',
    'fulfillment.delivered_notification_sent',
    'return.refund_notification_sent',
    'invoice.sent',
  ].map((kind) => ({ kind, subjectType: 'order', Summary: EmailSummary, icon: MailIcon })),
]

for (const kind of [...kinds, ...customerKinds]) activityRegistry.register(kind)
