import { type CurrencyCode, RETURN_STATUSES, subsetOf } from '@spree/core'
import {
  currencyParts,
  formatMoney,
  isPositiveMoney,
  postSaleItemRow,
  returnAwaitsGoods,
  returnOwesNothing,
  returnRefundSummary,
  unitsToReceive,
  useMoneyLocale,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardAction,
  CardFooter,
  CardHeader,
  CardTitle,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
  FulfillmentItemList,
  ReturnReceiveDialog,
  ReturnRefundDialog,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  StatusBadge,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanknoteIcon,
  CheckCircleIcon,
  ClipboardCheckIcon,
  EllipsisVerticalIcon,
  PackageCheckIcon,
  PlusIcon,
  RotateCcwIcon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import type { Order, Return, ReturnLineItem } from '@spree/seller-sdk'
import i18n from 'i18next'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderReturns, useReturnActions } from '../../hooks/use-post-sale'
import { lineLabel } from './line-label'
import { CreateReturnDialog, fulfilledUnits } from './post-sale-create-dialogs'
import { useProductLink } from './use-product-link'

// Refunded and canceled returns are finished; offering a menu on them would
// open onto nothing.
const ACTIONABLE = subsetOf(RETURN_STATUSES, ['requested', 'approved', 'received'])
// Once goods have arrived the return can no longer be canceled.
const CANCELABLE = subsetOf(RETURN_STATUSES, ['requested', 'approved'])

/**
 * Goods coming back on this order.
 *
 * Each status change is its own action rather than an editable field, because
 * each carries different arguments — receiving records what actually arrived,
 * refunding decides where the money goes.
 */
export function ReturnsCard({
  order,
  creating,
  onCreatingChange,
}: {
  order: Order
  /** Whether the create dialog is open. Held by the caller, which offers it while there are none. */
  creating: boolean
  onCreatingChange: (creating: boolean) => void
}) {
  const productLink = useProductLink()
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { data, isError } = useOrderReturns(order.id)
  const { approve, cancel } = useReturnActions(order.id)

  const [receiving, setReceiving] = useState<Return | null>(null)
  const [refunding, setRefunding] = useState<Return | null>(null)

  const returns = data?.data ?? []
  const canCreate = fulfilledUnits(order).length > 0

  async function handleCancel(returnRecord: Return) {
    const ok = await confirm({
      title: t('orders.post_sale.returns.cancel_title', { number: returnRecord.number }),
      message: t('orders.post_sale.returns.cancel_message'),
      variant: 'destructive',
      confirmLabel: t('orders.post_sale.cancel'),
    })
    if (!ok) return
    cancel.mutate(returnRecord.id)
  }

  return (
    <>
      {(returns.length > 0 || isError) && (
        <Section>
          <SectionHeader>
            <SectionTitle tint="violet">
              <RotateCcwIcon className="size-4" />
              {t('orders.post_sale.returns.title')}
              {returns.length > 0 && <Badge variant="outline">{returns.length}</Badge>}
            </SectionTitle>
            {canCreate && (
              <SectionActions>
                <Button variant="outline" size="sm" onClick={() => onCreatingChange(true)}>
                  <PlusIcon className="size-4" />
                  {t('orders.post_sale.returns.create')}
                </Button>
              </SectionActions>
            )}
          </SectionHeader>

          <div className="flex flex-col gap-4">
            {returns.length === 0 && (
              <p role="alert" className="text-base text-destructive">
                {t('admin.errors.failed_to_load')}
              </p>
            )}
            {returns.map((returnRecord) => (
              <Card key={returnRecord.id}>
                <CardHeader>
                  <CardTitle className="text-base font-medium">
                    <StatusBadge
                      status={returnRecord.status}
                      label={t(`orders.post_sale.statuses.${returnRecord.status}`, {
                        defaultValue: returnRecord.status,
                      })}
                    />
                    <span className="text-base font-medium">{returnRecord.number}</span>
                  </CardTitle>
                  <CardAction>
                    {ACTIONABLE.includes(returnRecord.status) && (
                      <DropdownMenu>
                        <DropdownMenuTrigger asChild>
                          <Button variant="ghost" size="icon-xs">
                            <EllipsisVerticalIcon className="size-4" />
                            <span className="sr-only">{t('admin.actions.actions_menu')}</span>
                          </Button>
                        </DropdownMenuTrigger>
                        <DropdownMenuContent align="end">
                          {returnRecord.status === 'requested' && (
                            <DropdownMenuItem onClick={() => approve.mutate(returnRecord.id)}>
                              <CheckCircleIcon className="size-4" />
                              {t('orders.post_sale.approve')}
                            </DropdownMenuItem>
                          )}
                          {returnAwaitsGoods(returnRecord) && (
                            <DropdownMenuItem onClick={() => setReceiving(returnRecord)}>
                              <PackageCheckIcon className="size-4" />
                              {t('orders.post_sale.returns.receive')}
                            </DropdownMenuItem>
                          )}
                          {returnRecord.status === 'received' && (
                            <DropdownMenuItem onClick={() => setRefunding(returnRecord)}>
                              {returnOwesNothing(returnRecord.refundable_total) ? (
                                <>
                                  <ClipboardCheckIcon className="size-4" />
                                  {t('admin.pages.orders.detail.returns.actions.complete')}
                                </>
                              ) : (
                                <>
                                  <BanknoteIcon className="size-4" />
                                  {t('orders.post_sale.returns.refund')}
                                </>
                              )}
                            </DropdownMenuItem>
                          )}
                          {CANCELABLE.includes(returnRecord.status) && (
                            <>
                              <DropdownMenuSeparator />
                              <DropdownMenuItem
                                variant="destructive"
                                onClick={() => handleCancel(returnRecord)}
                              >
                                <XCircleIcon className="size-4" />
                                {t('orders.post_sale.cancel')}
                              </DropdownMenuItem>
                            </>
                          )}
                        </DropdownMenuContent>
                      </DropdownMenu>
                    )}
                  </CardAction>
                </CardHeader>

                <FulfillmentItemList
                  productLink={productLink}
                  rows={(returnRecord.return_line_items ?? []).map((line) => ({
                    ...postSaleItemRow(line.id, line, order.items ?? []),
                    badges: <ReturnLineBadges line={line} />,
                  }))}
                />
                <RefundSummaryFooter returnRecord={returnRecord} currency={order.currency} />
              </Card>
            ))}
          </div>
        </Section>
      )}

      <CreateReturnDialog order={order} open={creating} onOpenChange={onCreatingChange} />
      {receiving && (
        <ReceiveDialog
          orderId={order.id}
          returnRecord={receiving}
          onOpenChange={() => setReceiving(null)}
        />
      )}
      {refunding && (
        <RefundDialog
          orderId={order.id}
          order={order}
          returnRecord={refunding}
          onOpenChange={() => setRefunding(null)}
        />
      )}
    </>
  )
}

function RefundSummaryFooter({
  returnRecord,
  currency,
}: {
  returnRecord: Return
  currency: CurrencyCode
}) {
  const { t } = useTranslation()
  const locale = useMoneyLocale()
  const summary = returnRefundSummary(returnRecord, currency, locale)

  return (
    <CardFooter className="justify-between text-base">
      <span className="text-muted-foreground">
        {summary.kind === 'owed'
          ? t('orders.post_sale.returns.refund_total')
          : t('orders.post_sale.returns.refunded')}
      </span>
      <span className="font-medium">
        {summary.kind === 'refunded_short'
          ? t('orders.post_sale.returns.refunded_of', {
              amount: summary.amount,
              total: summary.total,
            })
          : summary.amount}
      </span>
    </CardFooter>
  )
}

/** What arrived back against a line. */
function ReturnLineBadges({ line }: { line: ReturnLineItem }) {
  const { t } = useTranslation()

  return (
    <>
      {line.received_quantity > 0 && line.received_quantity < line.quantity && (
        <Badge variant="outline">
          {t('orders.post_sale.returns.partially_received', {
            received: line.received_quantity,
            quantity: line.quantity,
          })}
        </Badge>
      )}
      {line.received_quantity > line.resellable_quantity && (
        <Badge variant="outline">
          {t('orders.post_sale.returns.not_resellable_count', {
            count: line.received_quantity - line.resellable_quantity,
          })}
        </Badge>
      )}
    </>
  )
}

/** What the seller records as having arrived back. */
function ReceiveDialog({
  orderId,
  returnRecord,
  onOpenChange,
}: {
  orderId: string
  returnRecord: Return
  onOpenChange: (open: boolean) => void
}) {
  const { receive } = useReturnActions(orderId)

  return (
    <ReturnReceiveDialog
      lines={(returnRecord.return_line_items ?? [])
        .filter((line) => unitsToReceive(line) > 0)
        .map((line) => ({
          id: line.id,
          label: lineLabel(line.name, line.variant, line.variant_id),
          quantity: unitsToReceive(line),
        }))}
      onClose={() => onOpenChange(false)}
      pending={receive.isPending}
      onSubmit={(items) => {
        receive
          .mutateAsync({ returnId: returnRecord.id, items })
          .then(() => onOpenChange(false))
          .catch(() => undefined)
      }}
    />
  )
}

/**
 * The seller took the money for their own child order, so giving it back is
 * theirs. The currency is the order's — a seller has none of their own.
 */
function RefundDialog({
  orderId,
  order,
  returnRecord,
  onOpenChange,
}: {
  orderId: string
  order: Order
  returnRecord: Return
  onOpenChange: (open: boolean) => void
}) {
  const { refund } = useReturnActions(orderId)
  const { symbol: currencySymbol } = currencyParts(order.currency, i18n.language)

  return (
    <ReturnRefundDialog
      refundableTotal={returnRecord.refundable_total}
      owesNothing={returnOwesNothing(returnRecord.refundable_total)}
      refundTaxTotal={
        isPositiveMoney(returnRecord.refund_tax_total)
          ? formatMoney(returnRecord.refund_tax_total, order.currency, i18n.language)
          : undefined
      }
      currencySymbol={currencySymbol}
      onClose={() => onOpenChange(false)}
      pending={refund.isPending}
      onSubmit={({ refundMethod, amount }) => {
        refund
          .mutateAsync({ returnId: returnRecord.id, refundMethod, amount })
          .then(() => onOpenChange(false))
          .catch(() => undefined)
      }}
    />
  )
}
