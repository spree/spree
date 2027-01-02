import type { Order, Return, ReturnLineItem } from '@spree/admin-sdk'
import { type CurrencyCode, RETURN_STATUSES, subsetOf } from '@spree/core'
import {
  currencyParts,
  formatAmount,
  holdsPermission,
  isPositiveMoney,
  postSaleItemRow,
  returnAwaitsGoods,
  returnOwesNothing,
  returnRefundSummary,
  Subject,
  unitsToReceive,
  useMetadataSheet,
  useMoneyLocale,
  usePermissions,
  ViewMetadataMenuItem,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardAction,
  CardContent,
  CardFooter,
  CardHeader,
  CardTitle,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
  FulfillmentItemList,
  hasMetadata,
  type RefundMethod,
  type ReturnReceiptItem,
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
  TagIcon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderReturns, useReturnActions } from '../../hooks/use-returns'
import { variantLabel } from '../../lib/variant-label'
import { CustomFieldsMenuItem, useCustomFieldsSheet } from './custom-fields/custom-fields-sheet'
import { ShippingDocuments } from './orders/shipping-documents'
import { ShippingLabelRow } from './orders/shipping-label-row'
import { CreateReturnDialog, fulfilledUnits } from './post-sale-create-dialogs'
import { useProductLink } from './variant-link'

// Statuses that still offer an action; refunded and canceled are done and
// would render a menu button that opens onto nothing.
const RETURN_ACTIONABLE = subsetOf(RETURN_STATUSES, ['requested', 'approved', 'received'])
// Once goods have arrived the return can no longer be canceled.
const RETURN_CANCELABLE = subsetOf(RETURN_STATUSES, ['requested', 'approved'])
const RETURN_RECEIVED = subsetOf(RETURN_STATUSES, ['received', 'refunded'])

/**
 * Returns on an order. Each status change is a distinct action rather than an
 * editable status field, because each one carries its own arguments —
 * receiving records what actually arrived, refunding picks where the money
 * goes.
 */
export function OrderReturnsCard({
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
  const orderId = order.id
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { data, isError } = useOrderReturns(orderId)
  const { create, approve, receive, refund, cancel, buyLabel, refundLabel, deleteLabel } =
    useReturnActions(orderId)
  // Paying the customer back is the refunds permission's, not the orders
  // one's: the API refuses a refund without it, so the action is not offered.
  const { permissions, permissionKeys } = usePermissions()
  const canRefund = permissionKeys.includes('write_refunds')
  // Return labels are fulfillment records: a return leaves them out for a
  // caller who may not read those, and changing one needs that permission.
  const canChangeLabels = holdsPermission(
    permissionKeys,
    'write_fulfillments',
    permissions.can('create', Subject.ShippingLabel),
  )

  const [receiving, setReceiving] = useState<Return | null>(null)
  const [refunding, setRefunding] = useState<Return | null>(null)
  const metadataSheet = useMetadataSheet()

  const returns = data?.data ?? []
  const customFieldsSheet = useCustomFieldsSheet('return', { enabled: returns.length > 0 })
  const canCreate = fulfilledUnits(order).length > 0

  return (
    <>
      {(returns.length > 0 || isError) && (
        <Section>
          <SectionHeader>
            <SectionTitle tint="violet">
              <RotateCcwIcon className="size-4" />
              {t('admin.pages.orders.detail.section_returns')}
              {returns.length > 0 && <Badge variant="outline">{returns.length}</Badge>}
            </SectionTitle>
            <SectionActions>
              <Button
                variant="outline"
                size="sm"
                disabled={!canCreate}
                title={
                  canCreate ? undefined : t('admin.pages.orders.detail.returns.empty_no_units')
                }
                onClick={() => onCreatingChange(true)}
              >
                <PlusIcon className="size-4" />
                {t('admin.pages.orders.detail.returns.actions.create')}
              </Button>
            </SectionActions>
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
                    <StatusBadge status={returnRecord.status} />
                    <span className="text-base font-medium">{returnRecord.number}</span>
                  </CardTitle>

                  {(RETURN_ACTIONABLE.includes(returnRecord.status) ||
                    hasMetadata(returnRecord.metadata) ||
                    customFieldsSheet.available) && (
                    <CardAction>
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
                              {t('admin.pages.orders.detail.returns.actions.approve')}
                            </DropdownMenuItem>
                          )}
                          {returnAwaitsGoods(returnRecord) && (
                            <DropdownMenuItem onClick={() => setReceiving(returnRecord)}>
                              <PackageCheckIcon className="size-4" />
                              {t('admin.pages.orders.detail.returns.actions.receive')}
                            </DropdownMenuItem>
                          )}
                          {returnRecord.status === 'received' && canRefund && (
                            <DropdownMenuItem onClick={() => setRefunding(returnRecord)}>
                              {returnOwesNothing(returnRecord.refundable_total) ? (
                                <>
                                  <ClipboardCheckIcon className="size-4" />
                                  {t('admin.pages.orders.detail.returns.actions.complete')}
                                </>
                              ) : (
                                <>
                                  <BanknoteIcon className="size-4" />
                                  {t('admin.pages.orders.detail.returns.actions.refund')}
                                </>
                              )}
                            </DropdownMenuItem>
                          )}
                          <CustomFieldsMenuItem
                            sheet={customFieldsSheet}
                            id={returnRecord.id}
                            name={returnRecord.number}
                          />
                          <ViewMetadataMenuItem
                            metadata={returnRecord.metadata}
                            externalReferences={returnRecord.external_references}
                            onClick={() =>
                              metadataSheet.show(
                                returnRecord.metadata,
                                returnRecord.number,
                                returnRecord.external_references,
                              )
                            }
                          />
                          {RETURN_CANCELABLE.includes(returnRecord.status) && (
                            <>
                              <DropdownMenuSeparator />
                              <DropdownMenuItem
                                variant="destructive"
                                onClick={async () => {
                                  if (
                                    await confirm({
                                      message: t(
                                        'admin.pages.orders.detail.returns.confirm.cancel',
                                        {
                                          number: returnRecord.number,
                                        },
                                      ),
                                      variant: 'destructive',
                                      confirmLabel: t(
                                        'admin.pages.orders.detail.returns.confirm.cancel_confirm',
                                      ),
                                      cancelLabel: t(
                                        'admin.pages.orders.detail.returns.confirm.cancel_dismiss',
                                      ),
                                    })
                                  ) {
                                    cancel.mutate({ returnId: returnRecord.id })
                                  }
                                }}
                              >
                                <XCircleIcon className="size-4" />
                                {t('admin.actions.cancel')}
                              </DropdownMenuItem>
                            </>
                          )}
                        </DropdownMenuContent>
                      </DropdownMenu>
                    </CardAction>
                  )}
                </CardHeader>

                {returnRecord.labels && (
                  <ReturnLabel
                    returnRecord={returnRecord}
                    onBuy={
                      canChangeLabels
                        ? () => buyLabel.mutate({ returnId: returnRecord.id })
                        : undefined
                    }
                    onRefund={
                      canChangeLabels
                        ? (labelId) => refundLabel.mutate({ returnId: returnRecord.id, labelId })
                        : undefined
                    }
                    onDelete={
                      canChangeLabels
                        ? (labelId) => deleteLabel.mutate({ returnId: returnRecord.id, labelId })
                        : undefined
                    }
                    isBuying={buyLabel.isPending}
                    isRefunding={refundLabel.isPending}
                  />
                )}

                <FulfillmentItemList
                  productLink={productLink}
                  rows={(returnRecord.return_line_items ?? []).map((line) => ({
                    ...postSaleItemRow(line.id, line, order.items ?? []),
                    badges: <ReturnLineBadges line={line} status={returnRecord.status} />,
                  }))}
                />
                {returnRecord.stock_location?.name && (
                  <CardContent className="py-3 text-muted-foreground">
                    {t('admin.pages.orders.detail.returns.returning_to', {
                      name: returnRecord.stock_location.name,
                    })}
                  </CardContent>
                )}

                <RefundSummaryFooter returnRecord={returnRecord} currency={order.currency} />
              </Card>
            ))}
          </div>
        </Section>
      )}

      {creating && (
        <CreateReturnDialog
          order={order}
          onClose={() => onCreatingChange(false)}
          onSubmit={(params) => {
            create.mutate(params)
            onCreatingChange(false)
          }}
        />
      )}

      {receiving && (
        <ReceiveDialog
          returnRecord={receiving}
          onClose={() => setReceiving(null)}
          onSubmit={(items) => {
            receive.mutate({ returnId: receiving.id, items })
            setReceiving(null)
          }}
        />
      )}

      {refunding && (
        <RefundDialog
          returnRecord={refunding}
          currency={order.currency}
          onClose={() => setRefunding(null)}
          onSubmit={(params) => {
            refund.mutate({ returnId: refunding.id, ...params })
            setRefunding(null)
          }}
        />
      )}

      {metadataSheet.sheet}
      {customFieldsSheet.sheet}
    </>
  )
}

/** A return is only worth a label while the goods are still coming back. */
const RETURN_LABEL_STATUSES = subsetOf(RETURN_STATUSES, ['requested', 'approved'])

/**
 * The prepaid label for the parcel coming back, and the button to buy one.
 *
 * Bought through the carrier that shipped the goods out, since that is the
 * account the merchant has. Refunding and printing are the same actions an
 * outbound label offers, so they share a component.
 */
function ReturnLabel({
  returnRecord,
  onBuy,
  onRefund,
  onDelete,
  isBuying,
  isRefunding,
}: {
  returnRecord: Return
  /** Left out, with the others, when the caller may not change labels. */
  onBuy?: () => void
  onRefund?: (labelId: string) => void
  onDelete?: (labelId: string) => void
  isBuying: boolean
  isRefunding: boolean
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()

  const activeLabel = (returnRecord.labels ?? []).find((label) => label.status !== 'refunded')
  const canBuy = !activeLabel && !!onBuy && RETURN_LABEL_STATUSES.includes(returnRecord.status)

  if (activeLabel) {
    return (
      <>
        <ShippingLabelRow
          label={activeLabel}
          isRefunding={isRefunding}
          onRefund={onRefund && (() => onRefund(activeLabel.id))}
          onDelete={onDelete && (() => onDelete(activeLabel.id))}
        />
        <ShippingDocuments documents={returnRecord.documents} />
      </>
    )
  }

  if (!canBuy) return null

  return (
    <CardContent className="mx-5 px-0 flex items-center justify-between border-b border-border-subtle py-3.5 text-base">
      <span className="text-muted-foreground">
        {t('admin.pages.orders.detail.returns.no_label')}
      </span>
      <Button
        type="button"
        size="sm"
        variant="outline"
        disabled={isBuying}
        onClick={async () => {
          // Buying charges the carrier account, so it gets an explicit yes
          // even though nothing is destroyed.
          if (
            await confirm({
              message: t('admin.pages.orders.detail.returns.buy_label_confirm'),
              confirmLabel: t('admin.pages.orders.detail.returns.buy_label'),
            })
          ) {
            onBuy?.()
          }
        }}
      >
        <TagIcon data-icon="inline-start" />
        {isBuying ? t('admin.actions.saving') : t('admin.pages.orders.detail.returns.buy_label')}
      </Button>
    </CardContent>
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
  const moneyLocale = useMoneyLocale()
  const summary = returnRefundSummary(returnRecord, currency, moneyLocale)

  return (
    <CardFooter className="justify-between text-base">
      <span className="text-muted-foreground">
        {summary.kind === 'owed'
          ? t('admin.pages.orders.detail.returns.refund_total')
          : t('admin.pages.orders.detail.returns.refunded')}
      </span>
      <span className="font-medium">
        {summary.kind === 'refunded_short'
          ? t('admin.pages.orders.detail.returns.refunded_of', {
              amount: summary.amount,
              total: summary.total,
            })
          : summary.amount}
      </span>
    </CardFooter>
  )
}

/** What arrived back against a line, once the return has been received. */
function ReturnLineBadges({ line, status }: { line: ReturnLineItem; status: string }) {
  const { t } = useTranslation()
  if (!RETURN_RECEIVED.includes(status)) return null

  const unresellable = line.received_quantity - line.resellable_quantity

  return (
    <>
      <Badge variant="outline">
        {t('admin.pages.orders.detail.returns.received_of', {
          received: line.received_quantity,
          requested: line.quantity,
        })}
      </Badge>
      {unresellable > 0 && (
        <Badge variant="outline">
          {t('admin.pages.orders.detail.returns.not_resellable_count', { count: unresellable })}
        </Badge>
      )}
    </>
  )
}

/**
 * Partial and damaged receipt is the normal case, so the dialog opens with
 * every line editable rather than hiding that behind an "advanced" toggle.
 * Lines whose every unit has arrived are left out.
 */
function ReceiveDialog({
  returnRecord,
  onClose,
  onSubmit,
}: {
  returnRecord: Return
  onClose: () => void
  onSubmit: (items: ReturnReceiptItem[]) => void
}) {
  return (
    <ReturnReceiveDialog
      lines={(returnRecord.return_line_items ?? [])
        .filter((line) => unitsToReceive(line) > 0)
        .map((line) => ({
          id: line.id,
          label: variantLabel(line.variant, line.variant_id),
          quantity: unitsToReceive(line),
        }))}
      onClose={onClose}
      onSubmit={onSubmit}
    />
  )
}

function RefundDialog({
  returnRecord,
  currency,
  onClose,
  onSubmit,
}: {
  returnRecord: Return
  currency: CurrencyCode
  onClose: () => void
  onSubmit: (params: { refundMethod: RefundMethod; amount?: string }) => void
}) {
  const moneyLocale = useMoneyLocale()
  const { symbol: currencySymbol } = currencyParts(currency, moneyLocale)

  return (
    <ReturnRefundDialog
      refundableTotal={returnRecord.refundable_total}
      owesNothing={returnOwesNothing(returnRecord.refundable_total)}
      refundTaxTotal={
        isPositiveMoney(returnRecord.refund_tax_total)
          ? formatAmount(returnRecord.refund_tax_total, currency, moneyLocale)
          : undefined
      }
      currencySymbol={currencySymbol}
      onClose={onClose}
      onSubmit={onSubmit}
    />
  )
}
