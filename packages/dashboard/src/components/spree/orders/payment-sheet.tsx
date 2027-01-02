import type { Payment } from '@spree/admin-sdk'
import {
  AVS_UNAVAILABLE_CODES,
  AVS_UNVERIFIED_REASON_CODES,
  type AvsParts,
  avsCodeParts,
  type CardCheckOutcome,
  type CurrencyCode,
  CVV_UNAVAILABLE_CODES,
  cvvCodeOutcome,
  normalizeCardCheckCode,
} from '@spree/core'
import {
  formatAmount,
  Money,
  RecordMetadataSection,
  useMoneyLocale,
  useStore,
} from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Badge,
  Button,
  CopyToClipboardButton,
  PaymentIcon,
  RelativeTime,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  StatusBadge,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  walletLabel,
} from '@spree/dashboard-ui'
import {
  CircleAlertIcon,
  CreditCardIcon,
  ExternalLinkIcon,
  ShieldAlertIcon,
  ShieldCheckIcon,
  Undo2Icon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import type { TFunction } from 'i18next'
import { Fragment, type ReactNode, useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import { PaymentMethodLogo } from '../payments/payment-method-logo'
import { PaymentSourceIcon, paymentCard, paymentSourceLabel } from './payment-source'

export type CheckOutcome = CardCheckOutcome

const OUTCOME_VARIANTS = {
  passed: 'success',
  failed: 'destructive',
  unavailable: 'warning',
  not_checked: 'outline',
} as const

// The backend's risk flag decides whether a check is risky; the code only
// tells a failure from a check that was not run. A risky result always reads
// as one of the two, even with a blank code, so its warning is never lost.
function riskyOutcome(code: string | null, unavailableCodes: ReadonlySet<string>): CheckOutcome {
  const normalized = normalizeCardCheckCode(code)
  return normalized && unavailableCodes.has(normalized) ? 'unavailable' : 'failed'
}

export function addressCheck(payment: Pick<Payment, 'avs_response' | 'avs_risky'>): CheckOutcome {
  if (payment.avs_risky) return riskyOutcome(payment.avs_response, AVS_UNAVAILABLE_CODES)
  return normalizeCardCheckCode(payment.avs_response) ? 'passed' : 'not_checked'
}

export function securityCodeCheck(
  payment: Pick<Payment, 'cvv_response_code' | 'cvv_risky'>,
): CheckOutcome {
  if (payment.cvv_risky) return riskyOutcome(payment.cvv_response_code, CVV_UNAVAILABLE_CODES)
  return normalizeCardCheckCode(payment.cvv_response_code) ? 'passed' : 'not_checked'
}

/**
 * What to tell the merchant about a security code check: the code's own
 * meaning when it has one that agrees with the outcome, otherwise the
 * outcome's. A key under `payment_details.security_code_detail`.
 */
export function securityCodeDetail(
  payment: Pick<Payment, 'cvv_response_code' | 'cvv_risky'>,
): string {
  // The code's own meaning only when it agrees with Spree's risk flag, so the
  // explanation never says "matched" beside a failed badge.
  const outcome = securityCodeCheck(payment)
  const code = normalizeCardCheckCode(payment.cvv_response_code)
  return code && cvvCodeOutcome(code) === outcome ? code : outcome
}

/**
 * What to tell the merchant about an address check: how the street line and
 * the postal code each fared when the code says, otherwise why it was not
 * checked, otherwise the outcome's meaning. A reason is a key under
 * `payment_details.address_detail`.
 */
export function addressDetail(
  payment: Pick<Payment, 'avs_response' | 'avs_risky'>,
): { parts: AvsParts } | { reason: string } {
  const outcome = addressCheck(payment)
  const code = normalizeCardCheckCode(payment.avs_response)
  const parts = avsCodeParts(code)
  if (outcome === 'not_checked' || !code || !parts) return { reason: outcome }

  // A failed check whose parts show no mismatch would read as nothing wrong
  // beside a failed badge, so it says the outcome instead.
  const anyMismatch = parts.street === 'no_match' || parts.postal_code === 'no_match'
  const anyChecked = parts.street !== 'unverified' || parts.postal_code !== 'unverified'
  if (anyChecked && (outcome !== 'failed' || anyMismatch)) return { parts }
  if (outcome === 'unavailable' && AVS_UNVERIFIED_REASON_CODES.has(code)) return { reason: code }
  return { reason: outcome }
}

/**
 * What the merchant can do about a risky check, as a key under
 * `payment_details.next_step`, or null when nothing is needed.
 */
export function checkNextStep(
  check: 'address' | 'security_code',
  outcome: CheckOutcome,
): string | null {
  if (outcome === 'failed') return `${check}_failed`
  if (outcome === 'unavailable') return 'unavailable'
  return null
}

/**
 * What to do about each of a card payment's checks. When neither could be run
 * they share one piece of advice, given once, under the security code row.
 */
export function cardCheckNextSteps(
  payment: Pick<Payment, 'avs_response' | 'avs_risky' | 'cvv_response_code' | 'cvv_risky'>,
): { address: string | null; security_code: string | null } {
  const address = addressCheck(payment)
  const securityCode = securityCodeCheck(payment)
  const shared = address === 'unavailable' && securityCode === 'unavailable'

  return {
    address: shared ? null : checkNextStep('address', address),
    security_code: checkNextStep('security_code', securityCode),
  }
}

/**
 * The worst of a card payment's two checks when either is risky, for the
 * warning on the payments table — so the table and this dialog agree.
 */
export function riskyCardChecks(
  payment: Pick<Payment, 'avs_response' | 'avs_risky' | 'cvv_response_code' | 'cvv_risky'>,
): 'failed' | 'unavailable' | null {
  const outcomes = [addressCheck(payment), securityCodeCheck(payment)]
  if (outcomes.includes('failed')) return 'failed'
  if (outcomes.includes('unavailable')) return 'unavailable'
  return null
}

/**
 * Where Spree keeps what the gateway said when it refused a payment: a list
 * of `{ message, code }` under this key of the payment's metadata.
 */
const GATEWAY_REFUSALS_KEY = 'gateway_processing_errors'

/** A refusal in the gateway's own words, its own code, or both. */
export type GatewayRefusal = { message?: string; code?: string }

/** Why the gateway refused the payment, oldest first. */
export function gatewayRefusals(payment: Pick<Payment, 'metadata'>): GatewayRefusal[] {
  const entries = payment.metadata?.[GATEWAY_REFUSALS_KEY]
  if (!Array.isArray(entries)) return []

  return entries.flatMap((entry) => {
    const { message, code } = (entry ?? {}) as { message?: unknown; code?: unknown }
    const refusal: GatewayRefusal = {
      ...(typeof message === 'string' && message.trim() ? { message } : {}),
      ...(typeof code === 'string' && code.trim() ? { code } : {}),
    }
    return Object.keys(refusal).length > 0 ? [refusal] : []
  })
}

/**
 * The reason Spree recorded for a failed payment, and what it means for the
 * operator when there is an explanation for it.
 */
export function failureReason(
  payment: Pick<Payment, 'failure_kind'>,
  t: TFunction,
): { reason: string; description?: string } | null {
  const kind = payment.failure_kind
  if (!kind) return null

  const description = t(`admin.orders.payment_failure_descriptions.${kind}`, { defaultValue: '' })
  return {
    reason: t(`admin.orders.payment_failure_kinds.${kind}`, {
      defaultValue: kind.replace(/_/g, ' '),
    }),
    ...(description ? { description } : {}),
  }
}

/**
 * A failed payment whose capture the gateway refused: capturing it asks the
 * same authorization again, so the action says it is a retry.
 */
export function isCaptureRetry(payment: Pick<Payment, 'status' | 'capture_events'>): boolean {
  return payment.status === 'failed' && (payment.capture_events ?? []).length > 0
}

/**
 * A payment's status. A pending card payment that can be captured holds an
 * authorization, the same thing the order's status calls it, so the two never
 * disagree. One waiting on its provider names what it is waiting for: a
 * capture or a void the provider accepted and has not answered yet.
 */
export function PaymentStatusBadge({ payment }: { payment: Payment }) {
  const { t } = useTranslation()

  if (payment.status === 'pending' && payment.can_capture) {
    return <StatusBadge status="authorized" label={t('admin.orders.payment_statuses.authorized')} />
  }
  if (payment.status !== 'requested') return <StatusBadge status={payment.status} />

  return (
    <StatusBadge
      status="requested"
      label={
        payment.requested_action === 'capture'
          ? t('admin.orders.detail.payments_table.capture_requested')
          : t('admin.orders.detail.payments_table.void_requested')
      }
    />
  )
}

/** What the gateway said, oldest first: each message under a header naming where it came from, then its code. */
function GatewayRefusals({ refusals, gateway }: { refusals: GatewayRefusal[]; gateway?: string }) {
  const { t } = useTranslation()
  const messageLabel = gateway
    ? t('admin.orders.detail.payment_details.refusal_message_from', { gateway })
    : t('admin.orders.detail.payment_details.refusal_message')

  return (
    <ol data-testid="payment-gateway-refusals" className="space-y-4">
      {refusals.map((refusal, index) => (
        // A gateway can give the same reason twice; the order is the identity.
        // biome-ignore lint/suspicious/noArrayIndexKey: a fixed, append-only log
        <li key={index}>
          <dl>
            {refusal.message && (
              <>
                <dt className="font-medium">{messageLabel}</dt>
                <dd className="mb-2">{refusal.message}</dd>
              </>
            )}
            {refusal.code && (
              <>
                <dt className="font-medium">
                  {t('admin.orders.detail.payment_details.refusal_code')}
                </dt>
                <dd className="break-all font-mono text-sm">{refusal.code}</dd>
              </>
            )}
          </dl>
        </li>
      ))}
    </ol>
  )
}

/** Warns of a card payment's risky address or security code check. */
export function RiskyCardChecksBadge({ payment }: { payment: Payment }) {
  const { t } = useTranslation()
  const risky = riskyCardChecks(payment)
  if (!risky) return null

  return (
    <Badge variant="warning">
      <ShieldAlertIcon />
      {risky === 'failed'
        ? t('admin.orders.detail.payments_table.failed_card_checks')
        : t('admin.orders.detail.payments_table.card_checks_unavailable')}
    </Badge>
  )
}

/** Where a capture or refund stands with the provider: requested until it answers. */
function TransactionIdCell({ id }: { id: string | null }) {
  const { t } = useTranslation()
  if (!id) return <span className="text-muted-foreground">—</span>
  return (
    <span className="flex min-w-0 items-center gap-1">
      <span className="truncate font-mono text-xs">{id}</span>
      <CopyToClipboardButton
        value={id}
        aria-label={t('admin.orders.detail.payment_details.copy_transaction_id')}
      />
    </span>
  )
}

function SettlementStatusBadge({ status }: { status: string }) {
  const { t } = useTranslation()
  const labels: Record<string, string> = {
    requested: t('admin.orders.detail.payment_details.settlement_statuses.requested'),
    completed: t('admin.orders.detail.payment_details.settlement_statuses.completed'),
    failed: t('admin.orders.detail.payment_details.settlement_statuses.failed'),
  }

  return <StatusBadge status={status} label={labels[status]} />
}

/**
 * Everything about one payment: what it was paid with, why the gateway
 * refused it, what the card issuer reported, each capture and refund, and the
 * metadata integrations keep on it.
 */
export function PaymentSheet({
  payment,
  currency,
  open,
  onOpenChange,
  canCapture,
  canVoid,
  canAuthorize,
  onCapture,
  onVoid,
  onAuthorize,
  onRefund,
}: {
  payment: Payment
  currency: CurrencyCode
  open: boolean
  onOpenChange: (open: boolean) => void
  canCapture: boolean
  canVoid: boolean
  canAuthorize: boolean
  onCapture: () => void
  onVoid: () => void
  onAuthorize: () => void
  /** Given when some of the payment can still be refunded. */
  onRefund?: () => void
}) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const moneyLocale = useMoneyLocale()
  const captures = payment.capture_events ?? []
  const refunds = payment.refunds ?? []
  // Left out of the payment for a caller who may not read refunds; saying
  // there are none would be wrong.
  const refundsHidden = payment.refunds === undefined
  const refusals = gatewayRefusals(payment)
  // Only while it is why the payment failed: a retried payment keeps its old kind.
  const failure = payment.status === 'failed' ? failureReason(payment, t) : null
  const card = paymentCard(payment)
  const nextSteps = cardCheckNextSteps(payment)
  const gateway = payment.payment_method?.name
  const gatewayUrl = payment.gateway_dashboard_payment_url
  // The refusals have a section of their own, so the raw list is left out.
  const metadata = useMemo(() => {
    const { [GATEWAY_REFUSALS_KEY]: _refusals, ...rest } = payment.metadata ?? {}
    return rest
  }, [payment.metadata])

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>
            {t('admin.orders.detail.payment_details.title', { number: payment.number })}
          </SheetTitle>
          <SheetDescription>
            {t('admin.orders.detail.payment_details.description')}
          </SheetDescription>
        </SheetHeader>
        <div className="flex flex-1 flex-col gap-6 overflow-y-auto p-5">
          <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-3">
            <div className="flex min-w-0 items-center gap-3">
              <PaymentSourceIcon payment={payment} className="h-8" />
              <div className="min-w-0">
                <p className="truncate font-medium">{paymentSourceLabel(payment, t)}</p>
                {card?.month && card.year ? (
                  <p className="text-muted-foreground text-base">
                    {t('admin.orders.detail.payment_details.card_expires', {
                      date: `${String(card.month).padStart(2, '0')}/${card.year}`,
                    })}
                  </p>
                ) : null}
              </div>
            </div>
            <div className="flex flex-col items-end gap-1.5">
              <span className="font-semibold text-lg tabular-nums">
                <Money amount={payment.amount} currency={currency} />
              </span>
              <div className="flex flex-wrap justify-end gap-1.5">
                <PaymentStatusBadge payment={payment} />
                <RiskyCardChecksBadge payment={payment} />
              </div>
            </div>
          </div>

          {(refusals.length > 0 || failure) && (
            <Alert variant="destructive" data-testid="payment-refusals">
              <CircleAlertIcon />
              <AlertTitle>
                {gateway
                  ? t('admin.orders.detail.payment_details.refused_by', { gateway })
                  : t('admin.orders.detail.payment_details.refused')}
              </AlertTitle>
              <AlertDescription>
                {failure && (
                  <p>
                    <span data-testid="payment-failure-reason" className="block font-medium">
                      {failure.reason}
                    </span>
                    {failure.description && (
                      <span data-testid="payment-failure-description" className="block">
                        {failure.description}
                      </span>
                    )}
                  </p>
                )}
                {refusals.length > 0 && <GatewayRefusals refusals={refusals} gateway={gateway} />}
              </AlertDescription>
            </Alert>
          )}

          <dl className="grid grid-cols-[auto_1fr] items-center gap-x-6 gap-y-2 text-base">
            <dt className="text-muted-foreground">
              {t('admin.orders.detail.payments_table.method')}
            </dt>
            <dd>
              {payment.payment_method ? (
                <span className="flex min-w-0 items-center gap-2">
                  <PaymentMethodLogo method={payment.payment_method} className="size-6" />
                  <span className="truncate">{payment.payment_method.name}</span>
                </span>
              ) : (
                '—'
              )}
            </dd>
            <dt className="text-muted-foreground">
              {t('admin.orders.detail.payment_details.transaction_id')}
            </dt>
            <dd className="flex min-w-0 items-center gap-1">
              <span className="break-all font-mono text-xs">{payment.response_code ?? '—'}</span>
              {payment.response_code && (
                <CopyToClipboardButton
                  value={payment.response_code}
                  aria-label={t('admin.orders.detail.payment_details.copy_transaction_id')}
                />
              )}
            </dd>
            <dt className="text-muted-foreground">
              {t('admin.orders.detail.payment_details.created')}
            </dt>
            <dd>
              <RelativeTime iso={payment.created_at} timezone={timezone} />
            </dd>
            {card?.wallet_type && (
              <>
                <dt className="text-muted-foreground">
                  {t('admin.orders.detail.payment_details.wallet')}
                </dt>
                <dd className="flex items-center gap-2">
                  <PaymentIcon name={card.wallet_type} className="h-5" />
                  {walletLabel(card.wallet_type)}
                </dd>
              </>
            )}
            {payment.source_type === 'credit_card' && (
              <>
                <CheckRow
                  label={t('admin.orders.detail.payment_details.address_check')}
                  outcome={addressCheck(payment)}
                  code={payment.avs_response}
                  nextStep={nextSteps.address}
                >
                  <AddressCheckDetail payment={payment} />
                </CheckRow>
                <CheckRow
                  label={t('admin.orders.detail.payment_details.security_code_check')}
                  outcome={securityCodeCheck(payment)}
                  code={payment.cvv_response_code}
                  message={payment.cvv_response_message}
                  nextStep={nextSteps.security_code}
                >
                  {t(
                    `admin.orders.detail.payment_details.security_code_detail.${securityCodeDetail(payment)}`,
                  )}
                </CheckRow>
              </>
            )}
          </dl>

          <section className="flex flex-col gap-2">
            <h3 className="font-medium text-base">
              {t('admin.orders.detail.payment_details.captures')}
            </h3>
            {captures.length === 0 ? (
              <p className="text-muted-foreground text-base">
                {t('admin.orders.detail.payment_details.captures_empty')}
              </p>
            ) : (
              <div className="overflow-hidden rounded-card border border-card-edge bg-card">
                <Table roundedTop>
                  <TableHeader>
                    <TableRow>
                      <TableHead>{t('admin.orders.detail.payment_details.date')}</TableHead>
                      <TableHead>{t('admin.orders.detail.payments_table.state')}</TableHead>
                      <TableHead>
                        {t('admin.orders.detail.payment_details.transaction_id')}
                      </TableHead>
                      <TableHead className="text-right">{t('admin.fields.amount.label')}</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {captures.map((capture) => (
                      <TableRow key={capture.id} data-testid="payment-capture-row">
                        <TableCell>
                          <RelativeTime iso={capture.created_at} timezone={timezone} />
                        </TableCell>
                        <TableCell>
                          <SettlementStatusBadge status={capture.status} />
                        </TableCell>
                        <TableCell className="max-w-40">
                          <TransactionIdCell id={capture.transaction_id} />
                        </TableCell>
                        <TableCell className="text-right tabular-nums">
                          <Money amount={capture.amount} currency={currency} />
                        </TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </div>
            )}
          </section>

          <section className="flex flex-col gap-2">
            <div className="flex min-h-8 items-center justify-between gap-2">
              <h3 className="font-medium text-base">
                {t('admin.orders.detail.payment_details.refunds')}
              </h3>
              {onRefund && (
                <Button size="sm" variant="outline" onClick={onRefund}>
                  <Undo2Icon data-icon="inline-start" />
                  {t('admin.orders.detail.refund_form.open')}
                </Button>
              )}
            </div>
            {refundsHidden ? null : refunds.length === 0 ? (
              <p className="text-muted-foreground text-base">
                {t('admin.orders.detail.payment_details.refunds_empty')}
              </p>
            ) : (
              <div className="overflow-hidden rounded-card border border-card-edge bg-card">
                <Table roundedTop>
                  <TableHeader>
                    <TableRow>
                      <TableHead>{t('admin.orders.detail.payment_details.date')}</TableHead>
                      <TableHead>{t('admin.orders.detail.payments_table.state')}</TableHead>
                      <TableHead>
                        {t('admin.orders.detail.payment_details.transaction_id')}
                      </TableHead>
                      <TableHead className="text-right">{t('admin.fields.amount.label')}</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {refunds.map((refund) => (
                      <TableRow key={refund.id} data-testid="payment-refund-row">
                        <TableCell>
                          <RelativeTime iso={refund.created_at} timezone={timezone} />
                        </TableCell>
                        <TableCell>
                          <div className="flex flex-col gap-1">
                            <SettlementStatusBadge status={refund.status} />
                            {refund.failure_reason && (
                              <span className="text-muted-foreground text-xs">
                                {t('admin.orders.detail.payment_details.failure_reason', {
                                  reason: refund.failure_reason,
                                })}
                              </span>
                            )}
                          </div>
                        </TableCell>
                        <TableCell className="max-w-40">
                          <TransactionIdCell id={refund.transaction_id} />
                        </TableCell>
                        <TableCell className="text-right tabular-nums">
                          <Money amount={refund.amount} currency={currency} />
                        </TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </div>
            )}
          </section>

          <RecordMetadataSection
            metadata={metadata}
            externalReferences={payment.external_references}
          />
        </div>
        {(gatewayUrl || canCapture || canVoid || canAuthorize) && (
          <SheetFooter>
            {gatewayUrl && (
              <Button variant="outline" className="sm:mr-auto" asChild>
                <a href={gatewayUrl} target="_blank" rel="noopener noreferrer">
                  <ExternalLinkIcon data-icon="inline-start" />
                  {t('admin.orders.detail.payments_table.view_at_gateway', { gateway })}
                </a>
              </Button>
            )}
            {canVoid && (
              <Button variant="destructive" onClick={onVoid}>
                <XCircleIcon data-icon="inline-start" />
                {t('admin.pages.orders.detail.actions.void')}
              </Button>
            )}
            {canAuthorize && (
              <Button variant="outline" onClick={onAuthorize}>
                <ShieldCheckIcon data-icon="inline-start" />
                {t('admin.pages.orders.detail.actions.authorize')}
              </Button>
            )}
            {canCapture && (
              <Button onClick={onCapture}>
                <CreditCardIcon data-icon="inline-start" />
                {t(
                  isCaptureRetry(payment)
                    ? 'admin.orders.detail.payment_details.retry_capture_amount'
                    : 'admin.orders.detail.payment_details.capture_amount',
                  { amount: formatAmount(payment.amount, currency, moneyLocale) },
                )}
              </Button>
            )}
          </SheetFooter>
        )}
      </SheetContent>
    </Sheet>
  )
}

/**
 * One card check: the outcome, what it means in plain words and, when it is
 * risky, what to do about it. The gateway's raw code and message trail the
 * explanation, quietly, for whoever takes it up with the provider.
 */
function CheckRow({
  label,
  outcome,
  code: rawCode,
  message,
  nextStep,
  children,
}: {
  label: string
  outcome: CheckOutcome
  code: string | null
  message?: string | null
  nextStep: string | null
  children: ReactNode
}) {
  const { t } = useTranslation()
  const code = rawCode?.trim()

  return (
    <>
      <dt className="self-start pt-0.5 text-muted-foreground">{label}</dt>
      <dd className="flex min-w-0 flex-col items-start gap-1">
        <Badge variant={OUTCOME_VARIANTS[outcome]}>
          {t(`admin.orders.detail.payment_details.check.${outcome}`)}
        </Badge>
        <span className="text-muted-foreground text-sm">
          {children}
          {(code || message) && (
            <span className="ml-1.5 text-muted-foreground/70 text-xs">
              (
              {code && (
                <span className="whitespace-nowrap">
                  {t('admin.orders.detail.payment_details.code', { code })}
                </span>
              )}
              {code && message && ' · '}
              {message})
            </span>
          )}
        </span>
        {nextStep && (
          <span className="text-sm">
            {t(`admin.orders.detail.payment_details.next_step.${nextStep}`)}
          </span>
        )}
      </dd>
    </>
  )
}

/** How the street line and postal code each fared, or why neither was checked. */
function AddressCheckDetail({ payment }: { payment: Payment }) {
  const { t } = useTranslation()
  const detail = addressDetail(payment)
  if ('reason' in detail) {
    return <>{t(`admin.orders.detail.payment_details.address_detail.${detail.reason}`)}</>
  }

  return (
    <>
      {(['street', 'postal_code'] as const).map((part, index) => (
        <Fragment key={part}>
          {index > 0 && <span className="mx-1.5">·</span>}
          <span className={detail.parts[part] === 'no_match' ? 'text-destructive' : undefined}>
            {t(`admin.orders.detail.payment_details.address_parts.${part}.${detail.parts[part]}`)}
          </span>
        </Fragment>
      ))}
    </>
  )
}
