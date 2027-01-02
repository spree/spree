import type { Order, Payment } from '@spree/admin-sdk'
import { type CurrencyCode, compareMoney, isPositiveMoney } from '@spree/core'
import {
  adminClient,
  currencyParts,
  formatAmount,
  holdsPermission,
  Money,
  Subject,
  toastMutationError,
  useMoneyLocale,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  cn,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
  Field,
  FieldGroup,
  FieldLabel,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  insetRowClassName,
  RelativeTime,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Skeleton,
  StatusBadge,
  Switch,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  CircleAlertIcon,
  CreditCardIcon,
  EllipsisVerticalIcon,
  ExternalLinkIcon,
  InfoIcon,
  PlusIcon,
  ShieldCheckIcon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import { useQuery } from '@tanstack/react-query'
import { useNavigate, useSearch } from '@tanstack/react-router'
import i18n from 'i18next'
import { type FormEvent, useEffect, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderMutation } from '../../../hooks/use-order'
import { useOrderGroup } from '../../../hooks/use-seller-ledger'
import { translatedLabel } from '../../../lib/translated-label'
import { OrderAdjustmentActions } from './order-adjustments-cards'
import { OrderTotals } from './order-summary-card'
import { PaymentRefundDialog } from './payment-refund-dialog'
import {
  failureReason,
  gatewayRefusals,
  isCaptureRetry,
  PaymentSheet,
  PaymentStatusBadge,
  RiskyCardChecksBadge,
} from './payment-sheet'
import { PaymentSourceIcon, paymentSourceLabel } from './payment-source'

/** Whether a payment's own badge reads the same as the order's payment status. */
function saysOrderStatus(payment: Payment, order: Order): boolean {
  if (order.payment_status === 'authorized')
    return payment.status === 'pending' && payment.can_capture
  if (order.payment_status === 'paid') return payment.status === 'completed'
  return false
}

/** The order's payments, with its totals and what adds to them in the same card. */
export function PaymentsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const orderId = order.id
  const confirm = useConfirm()
  const moneyLocale = useMoneyLocale()
  const [addOpen, setAddOpen] = useState(false)

  // An order from a split checkout has no payments of its own: the customer
  // paid once, against the group. Reading `order.payments` there would render
  // "no payments" on an order that was paid in full.
  const {
    data: group,
    isPending: groupPending,
    isError: groupFailed,
  } = useOrderGroup(order.order_group_id)
  const grouped = !!order.order_group_id
  const sourcePayments = grouped ? group?.payments : order.payments
  const payments = useMemo(() => sourcePayments ?? [], [sourcePayments])
  // On a grouped order the payments arrive with the group, so until they do
  // there is nothing to say — rendering the empty state here would show "no
  // payments" on an order that was paid in full, which is the misreading this
  // whole branch exists to prevent.
  const awaitingGroup = grouped && groupPending
  const splits = order.payment_splits ?? []

  const captureMutation = useOrderMutation(orderId, (paymentId: string) =>
    adminClient.orders.payments.capture(orderId, paymentId, {}),
  )
  const voidMutation = useOrderMutation(orderId, (paymentId: string) =>
    adminClient.orders.payments.void(orderId, paymentId, {}),
  )
  const authorizeMutation = useOrderMutation(orderId, (paymentId: string) =>
    adminClient.orders.payments.authorize(orderId, paymentId, {}),
  )

  // One sheet for the list. It reads the payment from the order each time, so
  // a capture or a void made from the sheet shows in it at once.
  const [viewedId, setViewedId] = useState<string>()
  const [sheetOpen, setSheetOpen] = useState(false)
  const viewed = payments.find((payment) => payment.id === viewedId)

  function view(payment: Payment) {
    setViewedId(payment.id)
    setSheetOpen(true)
  }

  // A link to `?payment=` (a timeline entry) opens that payment, then drops
  // the parameter so the same link opens it again.
  const { payment: linkedId } = useSearch({ strict: false }) as { payment?: string }
  const navigate = useNavigate()
  useEffect(() => {
    if (!linkedId || awaitingGroup) return
    if (payments.some((payment) => payment.id === linkedId)) {
      setViewedId(linkedId)
      setSheetOpen(true)
    }
    navigate({
      to: '.',
      search: (prev: Record<string, unknown>) => ({ ...prev, payment: undefined }),
      replace: true,
      resetScroll: false,
    } as never)
  }, [linkedId, awaitingGroup, payments, navigate])

  // Capturing or voiding a grouped payment acts on every order in the
  // checkout, so this page only reads it.
  const canCapture = (payment: Payment) => !grouped && payment.can_capture
  const canVoid = (payment: Payment) => !grouped && payment.can_void
  const canAuthorize = (payment: Payment) => !grouped && payment.can_authorize

  // What is left to give back, as the server reckons it. On a split checkout
  // this order may take back only its own share.
  function refundable(payment: Payment): string | null {
    let left = payment.refundable_amount
    if (grouped) {
      const share = splits.find((split) => split.payment_id === payment.id)?.refundable_amount
      if (!share) return null
      if (compareMoney(share, left) < 0) left = share
    }
    return isPositiveMoney(left) ? left : null
  }
  const [refundOpen, setRefundOpen] = useState(false)
  const viewedRefundable = viewed ? refundable(viewed) : null
  // Nothing left to refund closes the form, so it never reopens by itself later.
  if (refundOpen && !viewedRefundable) setRefundOpen(false)

  async function capture(payment: Payment) {
    const retry = isCaptureRetry(payment)
    if (
      await confirm({
        message: t(
          retry
            ? 'admin.orders.detail.confirm.retry_capture_message'
            : 'admin.orders.detail.confirm.capture_message',
        ),
        variant: 'default',
        confirmLabel: t(
          retry
            ? 'admin.pages.orders.detail.actions.retry_capture'
            : 'admin.pages.orders.detail.actions.capture',
        ),
      })
    ) {
      captureMutation.mutate(payment.id, { onError: toastMutationError })
    }
  }

  async function authorize(payment: Payment) {
    if (
      await confirm({
        message: t('admin.orders.detail.confirm.authorize_message'),
        variant: 'default',
        confirmLabel: t('admin.pages.orders.detail.actions.authorize'),
      })
    ) {
      authorizeMutation.mutate(payment.id, { onError: toastMutationError })
    }
  }

  async function voidPayment(payment: Payment) {
    if (
      await confirm({
        message: t('admin.orders.detail.confirm.void_message', {
          number: payment.number,
          amount: formatAmount(payment.amount, order.currency, moneyLocale),
        }),
        variant: 'destructive',
        confirmLabel: t('admin.pages.orders.detail.actions.void'),
      })
    ) {
      voidMutation.mutate(payment.id, { onError: toastMutationError })
    }
  }

  // Above the card rather than inside it, so the list starts the card.
  const showSharedHelp = grouped && !awaitingGroup && !groupFailed && payments.length > 0

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <CreditCardIcon className="size-4" />
          {t('admin.pages.orders.detail.section_payments')}
          {payments.length > 0 && <Badge variant="outline">{payments.length}</Badge>}
        </SectionTitle>
        <SectionActions className="flex items-center gap-2">
          {/* A single payment in the same state already says it on its row. */}
          {order.payment_status &&
            !(payments.length === 1 && saysOrderStatus(payments[0], order)) && (
              <StatusBadge
                status={order.payment_status}
                label={translatedLabel('admin.orders.payment_statuses', order.payment_status)}
              />
            )}
          {/* Adding, capturing and voting a grouped payment acts on every
              order in the checkout, not just this one — so this order's page
              reads that money rather than moving it. */}
          {!grouped && (
            <Button size="sm" variant="outline" onClick={() => setAddOpen(true)}>
              <PlusIcon data-icon="inline-start" />
              {t('admin.actions.add')}
            </Button>
          )}
        </SectionActions>
      </SectionHeader>
      {showSharedHelp && (
        <p className="text-muted-foreground text-base">
          {t('admin.orders.detail.payments_table.shared_help')}
        </p>
      )}
      <Card>
        {awaitingGroup ? (
          <CardContent>
            <Skeleton className="h-24 w-full" />
          </CardContent>
        ) : grouped && groupFailed ? (
          // Distinct from the empty state below: a request that failed says
          // nothing about whether this order was paid, and reading "no payments"
          // off a network error is the misreading this branch exists to prevent.
          <CardContent>
            <p className="text-center text-destructive py-8">
              {t('admin.orders.detail.payments_table.load_error')}
            </p>
          </CardContent>
        ) : payments.length === 0 ? (
          <CardContent>
            <p className="text-base text-muted-foreground">
              {t('admin.pages.orders.detail.empty_payments')}
            </p>
          </CardContent>
        ) : (
          <ul className="divide-inset">
            {payments.map((payment) => (
              <PaymentItem
                key={payment.id}
                payment={payment}
                currency={order.currency}
                // What this order's share of a grouped payment came to.
                share={
                  grouped
                    ? (splits.find((split) => split.payment_id === payment.id)?.captured_amount ??
                      null)
                    : undefined
                }
                canCapture={canCapture(payment)}
                canVoid={canVoid(payment)}
                canAuthorize={canAuthorize(payment)}
                onView={() => view(payment)}
                onCapture={() => capture(payment)}
                onVoid={() => voidPayment(payment)}
                onAuthorize={() => authorize(payment)}
              />
            ))}
          </ul>
        )}
        <div className="mx-5 border-border-subtle border-t" />
        <OrderTotals order={order} />
        <OrderAdjustmentActions order={order} />
      </Card>
      {viewed && (
        <PaymentSheet
          payment={viewed}
          currency={order.currency}
          open={sheetOpen}
          onOpenChange={setSheetOpen}
          canCapture={canCapture(viewed)}
          canVoid={canVoid(viewed)}
          canAuthorize={canAuthorize(viewed)}
          onCapture={() => capture(viewed)}
          onVoid={() => voidPayment(viewed)}
          onAuthorize={() => authorize(viewed)}
          onRefund={viewedRefundable ? () => setRefundOpen(true) : undefined}
        />
      )}
      {viewed && viewedRefundable && (
        <PaymentRefundDialog
          orderId={orderId}
          orderGroupId={order.order_group_id}
          payment={viewed}
          refundable={viewedRefundable}
          currency={order.currency}
          open={refundOpen}
          onOpenChange={setRefundOpen}
        />
      )}
      <AddPaymentDialog order={order} open={addOpen} onOpenChange={setAddOpen} />
    </Section>
  )
}

/**
 * One payment: what it was paid with, where it stands and how much. The whole
 * row opens the payment; the menu holds what can be done to it.
 */
function PaymentItem({
  payment,
  currency,
  share,
  canCapture,
  canVoid,
  canAuthorize,
  onView,
  onCapture,
  onVoid,
  onAuthorize,
}: {
  payment: Payment
  currency: CurrencyCode
  /** This order's share of a grouped payment; left out on an order's own payment. */
  share?: string | null
  canCapture: boolean
  canVoid: boolean
  canAuthorize: boolean
  onView: () => void
  onCapture: () => void
  onVoid: () => void
  onAuthorize: () => void
}) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const paidWith = paymentSourceLabel(payment, t)
  const method = payment.payment_method?.name
  // Only while it is why the payment failed: the reason Spree recorded, else
  // the gateway's latest words, which the payment sheet shows in full.
  const refusal =
    payment.status === 'failed'
      ? (failureReason(payment, t)?.reason ??
        gatewayRefusals(payment)
          .filter((refusal) => refusal.message)
          .at(-1)?.message)
      : undefined

  return (
    <li data-testid="payment-item">
      <Item
        className={cn(
          insetRowClassName,
          'relative flex-nowrap items-start gap-3 border-0 has-[[data-payment-open]:hover]:bg-muted/50',
        )}
      >
        <ItemMedia className="mt-0.5">
          <PaymentSourceIcon payment={payment} />
        </ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle className="w-full flex-wrap gap-x-2 gap-y-1">
            {/* Stretched over the row, so the whole of it opens the payment. */}
            <button
              type="button"
              data-payment-open
              onClick={onView}
              aria-label={t('admin.orders.detail.payments_table.open', {
                number: payment.number,
              })}
              className="cursor-pointer text-left outline-none after:absolute after:inset-0 focus-visible:after:rounded-md focus-visible:after:ring-2 focus-visible:after:ring-ring/50"
            >
              {paidWith}
            </button>
            <PaymentStatusBadge payment={payment} />
            <RiskyCardChecksBadge payment={payment} />
          </ItemTitle>
          <ItemDescription className="line-clamp-1 flex flex-wrap gap-x-3">
            <span>{payment.number}</span>
            {method && method !== paidWith && <span>{method}</span>}
            <RelativeTime iso={payment.created_at} timezone={timezone} />
          </ItemDescription>
          {refusal && (
            <p className="flex items-start gap-1.5 text-danger text-base">
              <CircleAlertIcon className="mt-1 size-3.5 shrink-0" />
              <span data-testid="payment-row-failure" className="line-clamp-2">
                {refusal}
              </span>
            </p>
          )}
        </ItemContent>
        <ItemActions className="shrink-0 items-start gap-1">
          <div className="flex flex-col items-end">
            <span className="font-medium tabular-nums">
              <Money amount={payment.amount} currency={currency} />
            </span>
            {share !== undefined && (
              <span className="text-muted-foreground text-xs tabular-nums">
                {t('admin.orders.detail.payments_table.this_order')}{' '}
                <Money amount={share} currency={currency} />
              </span>
            )}
          </div>
          {/* Above the stretched button, or its clicks would open the payment. */}
          <div className="relative z-10">
            <PaymentActionsMenu
              payment={payment}
              canCapture={canCapture}
              canVoid={canVoid}
              canAuthorize={canAuthorize}
              onView={onView}
              onCapture={onCapture}
              onVoid={onVoid}
              onAuthorize={onAuthorize}
            />
          </div>
        </ItemActions>
      </Item>
    </li>
  )
}

function PaymentActionsMenu({
  payment,
  canCapture,
  canVoid,
  canAuthorize,
  onView,
  onCapture,
  onVoid,
  onAuthorize,
}: {
  payment: Payment
  canCapture: boolean
  canVoid: boolean
  canAuthorize: boolean
  onView: () => void
  onCapture: () => void
  onVoid: () => void
  onAuthorize: () => void
}) {
  const { t } = useTranslation()
  const dashboardUrl = payment.gateway_dashboard_payment_url

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="ghost" size="icon-xs">
          <EllipsisVerticalIcon className="size-4" />
          <span className="sr-only">{t('admin.actions.actions_menu')}</span>
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end">
        <DropdownMenuItem onClick={onView}>
          <InfoIcon className="size-4" />
          {t('admin.orders.detail.payments_table.view_details')}
        </DropdownMenuItem>
        {dashboardUrl && (
          <DropdownMenuItem asChild>
            <a href={dashboardUrl} target="_blank" rel="noopener noreferrer">
              <ExternalLinkIcon className="size-4" />
              {t('admin.orders.detail.payments_table.view_at_gateway', {
                gateway: payment.payment_method?.name,
              })}
            </a>
          </DropdownMenuItem>
        )}
        {canAuthorize && (
          <DropdownMenuItem onClick={onAuthorize}>
            <ShieldCheckIcon className="size-4" />
            {t('admin.pages.orders.detail.actions.authorize')}
          </DropdownMenuItem>
        )}
        {canCapture && (
          <DropdownMenuItem onClick={onCapture}>
            <CreditCardIcon className="size-4" />
            {t(
              isCaptureRetry(payment)
                ? 'admin.pages.orders.detail.actions.retry_capture'
                : 'admin.pages.orders.detail.actions.capture',
            )}
          </DropdownMenuItem>
        )}
        {canVoid && (
          <DropdownMenuItem variant="destructive" onClick={onVoid}>
            <XCircleIcon className="size-4" />
            {t('admin.pages.orders.detail.actions.void')}
          </DropdownMenuItem>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

function AddPaymentDialog({
  order,
  open,
  onOpenChange,
}: {
  order: Order
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const orderId = order.id
  const customerId = order.customer_id ?? undefined
  const [paymentMethodId, setPaymentMethodId] = useState<string>('')
  const [sourceId, setSourceId] = useState<string>('')
  // The server works out what is left to pay; nothing here repeats which payment statuses count.
  const defaultAmount = isPositiveMoney(order.amount_left_to_pay) ? order.amount_left_to_pay : ''
  const [amount, setAmount] = useState<string>(defaultAmount)
  const [capture, setCapture] = useState(false)
  const { symbol: currencySymbol } = currencyParts(order.currency, i18n.language)

  // Seed the amount from what is left to pay each time the dialog opens, and
  // only then: an order refreshing while it is open must not overwrite what
  // the merchant typed.
  const [seededOpen, setSeededOpen] = useState(false)
  if (open !== seededOpen) {
    setSeededOpen(open)
    if (open) setAmount(defaultAmount)
  }

  const { data: methodsData } = useQuery({
    queryKey: ['payment-methods'],
    queryFn: () => adminClient.paymentMethods.list({ limit: 50 }),
    enabled: open,
    staleTime: 60_000,
  })
  // Store credit is the customer's, so spending it needs that permission too.
  const { permissions, permissionKeys } = usePermissions()
  const canUseStoreCredit = holdsPermission(
    permissionKeys,
    'write_store_credits',
    permissions.can('update', Subject.StoreCredit),
  )
  // A method that needs a source is offered only when it can charge a saved
  // one with no buyer present; the rest take payment at checkout.
  const paymentMethods = (methodsData?.data ?? []).filter((m) =>
    m.type === 'store_credit'
      ? canUseStoreCredit
      : !m.source_required || m.unattended_payments_supported,
  )
  const selectedMethod = paymentMethods.find((m) => m.id === paymentMethodId)
  const isStoreCredit = selectedMethod?.type === 'store_credit'
  const sourceRequired = (selectedMethod?.source_required ?? false) && !isStoreCredit

  const { data: cardsData } = useQuery({
    queryKey: ['customer-credit-cards', customerId, paymentMethodId],
    queryFn: () =>
      adminClient.customers.creditCards.list(customerId as string, {
        limit: 50,
        q: { payment_method_id_eq: paymentMethodId },
      }),
    enabled: open && Boolean(customerId) && sourceRequired,
    staleTime: 30_000,
  })
  const savedCards = cardsData?.data ?? []
  const canSubmit = Boolean(paymentMethodId) && (!sourceRequired || Boolean(sourceId))

  const mutation = useOrderMutation(orderId, () =>
    isStoreCredit
      ? adminClient.orders.storeCredits.apply(orderId, amount ? { amount } : {})
      : adminClient.orders.payments.create(orderId, {
          payment_method_id: paymentMethodId,
          ...(sourceId ? { source_id: sourceId } : {}),
          // A number input, so the value is already canonical ("49.5").
          ...(amount ? { amount } : {}),
        }),
  )

  const captureMutation = useOrderMutation(orderId, (paymentId: string) =>
    adminClient.orders.payments.capture(orderId, paymentId, {}),
  )

  function reset() {
    setPaymentMethodId('')
    setSourceId('')
    setAmount('')
    setCapture(false)
  }

  // Drop a settled attempt's error when the dialog closes, so reopening it
  // doesn't greet the admin with a refusal from a payment method they've since
  // changed.
  function handleOpenChange(next: boolean) {
    if (!next && !mutation.isPending) mutation.reset()
    onOpenChange(next)
  }

  function clearSettledError() {
    if (mutation.isError) mutation.reset()
  }

  // Closing never resets an in-flight request, so one that fails after the
  // dialog is gone keeps its error into the next open. Clear it while closed.
  useEffect(() => {
    if (!open && mutation.isError) mutation.reset()
  }, [open, mutation.isError, mutation.reset])

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    if (!canSubmit) return

    mutation.mutate(undefined, {
      // A store credit charge answers with the order, not a payment, so there
      // is no payment id to capture — and no gateway to capture it at.
      onSuccess: (payment) => {
        if (capture && !isStoreCredit && payment && (payment as { id?: string }).id) {
          captureMutation.mutate((payment as { id: string }).id, {
            onSuccess: () => {
              onOpenChange(false)
              reset()
            },
            // The payment exists by now; staying open would let a retry create a second one.
            onError: (error) => {
              toastMutationError(error)
              onOpenChange(false)
              reset()
            },
          })
        } else {
          onOpenChange(false)
          reset()
        }
      },
      onError: toastMutationError,
    })
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.payment_form.title')}</DialogTitle>
          <DialogDescription>{t('admin.orders.detail.payment_form.description')}</DialogDescription>
        </DialogHeader>
        <form onSubmit={handleSubmit}>
          <DialogBody>
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="pay-method">
                  {t('admin.orders.detail.payment_form.method_label')}
                </FieldLabel>
                <Select
                  value={paymentMethodId}
                  onValueChange={(v) => {
                    setPaymentMethodId(v)
                    setSourceId('')
                    clearSettledError()
                  }}
                >
                  <SelectTrigger id="pay-method">
                    <SelectValue
                      placeholder={t('admin.orders.detail.payment_form.method_placeholder')}
                    >
                      {(value) =>
                        paymentMethods.find((m) => m.id === value)?.name ??
                        t('admin.orders.detail.payment_form.method_placeholder')
                      }
                    </SelectValue>
                  </SelectTrigger>
                  <SelectContent>
                    {paymentMethods.map((m) => (
                      <SelectItem key={m.id} value={m.id}>
                        {m.name}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </Field>

              {sourceRequired && (
                <Field>
                  <FieldLabel htmlFor="pay-source">
                    {t('admin.orders.detail.payment_form.source_label')}
                  </FieldLabel>
                  {!customerId ? (
                    <p className="text-base text-destructive">
                      {t('admin.orders.detail.payment_form.source_requires_customer')}
                    </p>
                  ) : savedCards.length === 0 ? (
                    <p className="text-base text-muted-foreground">
                      {t('admin.orders.detail.payment_form.no_saved_cards')}
                    </p>
                  ) : (
                    <Select
                      value={sourceId}
                      onValueChange={(v) => {
                        setSourceId(v)
                        clearSettledError()
                      }}
                    >
                      <SelectTrigger id="pay-source">
                        <SelectValue
                          placeholder={t('admin.orders.detail.payment_form.source_placeholder')}
                        >
                          {(value) => {
                            const card = savedCards.find((c) => c.id === value)
                            return card
                              ? `${card.brand} •••• ${card.last4} (${card.month}/${card.year})`
                              : t('admin.orders.detail.payment_form.source_placeholder')
                          }}
                        </SelectValue>
                      </SelectTrigger>
                      <SelectContent>
                        {savedCards.map((c) => (
                          <SelectItem key={c.id} value={c.id}>
                            {c.brand} •••• {c.last4} ({c.month}/{c.year})
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  )}
                </Field>
              )}

              <Field>
                <FieldLabel htmlFor="pay-amount">{t('admin.fields.amount.label')}</FieldLabel>
                <InputGroup>
                  <InputGroupAddon>
                    <InputGroupText>{currencySymbol}</InputGroupText>
                  </InputGroupAddon>
                  <InputGroupInput
                    id="pay-amount"
                    type="number"
                    step="any"
                    placeholder={defaultAmount || '0.00'}
                    value={amount}
                    onChange={(e) => {
                      setAmount(e.target.value)
                      clearSettledError()
                    }}
                  />
                </InputGroup>
                <p className="text-xs text-muted-foreground mt-1">
                  {t('admin.orders.detail.payment_form.amount_help')}
                </p>
              </Field>

              {!isStoreCredit && (
                <Field>
                  <label className="flex items-center gap-2 text-base" htmlFor="pay-capture">
                    <Switch id="pay-capture" checked={capture} onCheckedChange={setCapture} />
                    {t('admin.orders.detail.payment_form.capture_immediately')}
                  </label>
                </Field>
              )}

              {mutation.isError && (
                <p className="text-base text-destructive" role="alert">
                  {(mutation.error as Error).message}
                </p>
              )}
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => handleOpenChange(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button
              type="submit"
              disabled={!canSubmit || mutation.isPending || captureMutation.isPending}
            >
              {mutation.isPending || captureMutation.isPending
                ? t('admin.actions.saving')
                : t('admin.actions.add')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
