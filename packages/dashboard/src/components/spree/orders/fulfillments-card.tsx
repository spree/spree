import type { Delivery, Fulfillment, Order } from '@spree/admin-sdk'
import { FULFILLMENT_STATUSES, subsetOf } from '@spree/core'
import {
  type FulfillmentItemRow,
  formatAmount,
  fulfillmentItemRows,
  isPositiveMoney,
  Money,
  unfulfilledItemRows,
  useMetadataSheet,
  useMoneyLocale,
  useStockLocations,
  useStore,
  ViewMetadataMenuItem,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  CardFooter,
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
  DropdownMenuSeparator,
  DropdownMenuTrigger,
  Field,
  FieldError,
  FieldGroup,
  FieldLabel,
  FulfillmentItemList,
  type FulfillmentItemRowData,
  FulfillmentPanel,
  Input,
  type PostSaleSelection,
  type PostSaleUnit,
  QuantityPicker,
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
  StatusBadge,
  selectedUnits,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  EllipsisVerticalIcon,
  PackageCheckIcon,
  PencilIcon,
  PlusIcon,
  PrinterIcon,
  SplitIcon,
  TagIcon,
  TruckIcon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useFulfillmentActions } from '../../../hooks/use-fulfillments'
import { printPackingSlip } from '../../../lib/packing-slip'
import { translatedLabel } from '../../../lib/translated-label'
import {
  CustomFieldsMenuItem,
  type CustomFieldsSheet,
  useCustomFieldsSheet,
} from '../custom-fields/custom-fields-sheet'
import { useProductLink } from '../variant-link'
import { FulfillmentDeliveries } from './fulfillment-deliveries'
import { FulfillmentDeliveryDialog } from './fulfillment-delivery-dialog'
import { FulfillmentEditDialog } from './fulfillment-edit-dialog'
import { FulfillmentFulfillForm } from './fulfillment-fulfill-form'
import { FulfillmentLabelUploadDialog } from './fulfillment-label-upload-dialog'
import { FulfillmentMarkDeliveredDialog } from './fulfillment-mark-delivered-dialog'
import { OrderLineItemCustomFields } from './line-item-custom-fields'
import { LineItemPriceSource } from './line-item-price-source'
import { headerHasPrimaryAction } from './order-header'
import { ShippingDocuments } from './shipping-documents'
import { ShippingLabelRow } from './shipping-label-row'

/**
 * Hangs the agreement that priced each line off its row, and what the buyer
 * wrote on the line under it. Looked up by id from the order's items, since
 * the row carries only the narrow shape the grouping reads; a row keyed by
 * variant has no line item and gets nothing.
 */
function withPriceSource(rows: FulfillmentItemRow[], order: Order): FulfillmentItemRowData[] {
  const byId = new Map((order.items ?? []).map((item) => [item.id, item]))

  return rows.map((row) => {
    const lineItem = byId.get(row.key)
    return lineItem
      ? {
          ...row,
          priceSource: <LineItemPriceSource lineItem={lineItem} />,
          details: <OrderLineItemCustomFields orderId={order.id} lineItem={lineItem} />,
        }
      : row
  })
}

/**
 * A unit sitting in one fulfillment. Splitting moves units per variant rather
 * than per line item, because that is what the backend's transfer takes.
 */
type FulfillmentUnit = {
  variantId: string
  label: string
  quantity: number
}

function unitsOf(fulfillment: Fulfillment): FulfillmentUnit[] {
  return (fulfillment.fulfillment_items ?? []).flatMap((item) => {
    if (!item.variant_id) return []
    return [
      {
        variantId: item.variant_id,
        label: [item.name, item.options_text].filter(Boolean).join(' — ') || item.variant_id,
        quantity: item.quantity,
      },
    ]
  })
}

/**
 * Units no fulfillment has claimed, shaped for the create dialog. Only the
 * unclaimed remainder is offered: units already sitting in a fulfillment move
 * via Split, and shipped ones do not move at all.
 */
function orderUnits(order: Order): PostSaleUnit[] {
  return unfulfilledItemRows(order.items ?? [], order.fulfillments ?? []).map((row) => ({
    id: row.key,
    label: [row.name, row.optionsText].filter(Boolean).join(' — ') || row.key,
    quantity: row.quantity,
  }))
}

/**
 * Moves units into a new fulfillment. One variant per submit, because that is
 * the granularity the backend's transfer works at — splitting several variants
 * apart is several splits.
 */
function SplitFulfillmentDialog({
  orderId,
  fulfillment,
  open,
  onOpenChange,
}: {
  orderId: string
  fulfillment: Fulfillment
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { split } = useFulfillmentActions(orderId)
  const { data } = useStockLocations()

  const units = unitsOf(fulfillment)
  const [variantId, setVariantId] = useState(units[0]?.variantId ?? '')
  const [quantity, setQuantity] = useState(1)
  const [stockLocationId, setStockLocationId] = useState(fulfillment.stock_location_id ?? '')

  const unit = units.find((candidate) => candidate.variantId === variantId)
  const totalUnits = units.reduce((sum, candidate) => sum + candidate.quantity, 0)

  // Splitting off everything would leave the source empty — the backend
  // destroys it, which is a move rather than a split and almost never what was
  // meant. Changing the origin of the whole fulfillment does that properly.
  const wouldEmptySource = quantity >= totalUnits
  const invalid = !unit || quantity < 1 || quantity > unit.quantity || wouldEmptySource

  const variantOptions = units.map((candidate) => ({
    value: candidate.variantId,
    label: `${candidate.label} (${candidate.quantity})`,
  }))
  const locationOptions = (data?.data ?? []).map((location) => ({
    value: location.id,
    label: location.name,
  }))

  async function handleSubmit() {
    if (invalid) return
    if (
      !(await confirm({
        message: t('admin.orders.detail.fulfillments.confirm_split'),
        variant: 'destructive',
        confirmLabel: t('admin.orders.detail.fulfillments.split'),
      }))
    ) {
      return
    }

    split.mutate(
      {
        fulfillmentId: fulfillment.id,
        variant_id: variantId,
        quantity,
        stock_location_id: stockLocationId || undefined,
      },
      { onSuccess: () => onOpenChange(false) },
    )
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.fulfillments.split_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.fulfillments.split_description')}
          </DialogDescription>
        </DialogHeader>
        <DialogBody>
          <FieldGroup>
            <Field>
              <FieldLabel htmlFor="split-variant">
                {t('admin.orders.detail.fulfillments.split_item')}
              </FieldLabel>
              <Select
                items={variantOptions}
                value={variantId}
                onValueChange={(value) => {
                  setVariantId(value as string)
                  setQuantity(1)
                }}
              >
                <SelectTrigger id="split-variant">
                  <SelectValue placeholder={t('admin.common.select_placeholder')} />
                </SelectTrigger>
                <SelectContent>
                  {variantOptions.map((option) => (
                    <SelectItem key={option.value} value={option.value}>
                      {option.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </Field>

            <Field>
              <FieldLabel htmlFor="split-quantity">
                {t('admin.orders.detail.fulfillments.split_quantity')}
              </FieldLabel>
              <Input
                id="split-quantity"
                type="number"
                min={1}
                max={unit?.quantity ?? 1}
                value={quantity}
                onChange={(event) => setQuantity(Number(event.target.value))}
              />
              {wouldEmptySource && (
                <FieldError>{t('admin.orders.detail.fulfillments.split_would_empty')}</FieldError>
              )}
            </Field>

            {locationOptions.length > 0 && (
              <Field>
                <FieldLabel htmlFor="split-location">
                  {t('admin.orders.detail.fulfillments.ships_from')}
                </FieldLabel>
                <Select
                  items={locationOptions}
                  value={stockLocationId}
                  onValueChange={(value) => setStockLocationId(value as string)}
                >
                  <SelectTrigger id="split-location">
                    <SelectValue placeholder={t('admin.common.select_placeholder')} />
                  </SelectTrigger>
                  <SelectContent>
                    {locationOptions.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </Field>
            )}
          </FieldGroup>
        </DialogBody>
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
            {t('admin.actions.cancel')}
          </Button>
          <Button type="button" disabled={invalid || split.isPending} onClick={handleSubmit}>
            {split.isPending
              ? t('admin.actions.saving')
              : t('admin.orders.detail.fulfillments.split')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

/** Creates a fulfillment for chosen quantities of the not-yet-claimed units. */
function CreateFulfillmentDialog({
  order,
  open,
  onOpenChange,
}: {
  order: Order
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { create } = useFulfillmentActions(order.id)
  const { data } = useStockLocations()

  const units = orderUnits(order)
  const locations = data?.data ?? []
  const [stockLocationId, setStockLocationId] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [selection, setSelection] = useState<PostSaleSelection>({})

  const items = selectedUnits(selection).map(([itemId, quantity]) => ({
    item_id: itemId,
    quantity,
  }))

  const locationOptions = locations.map((location) => ({
    value: location.id,
    label: location.name,
  }))

  function handleSubmit() {
    if (!stockLocationId) return
    setError(null)
    create.mutate(
      {
        stock_location_id: stockLocationId,
        // Always explicit: the backend reads a missing list as "every
        // not-yet-shipped unit", which would drain existing fulfillments.
        items,
      },
      {
        onSuccess: () => {
          setSelection({})
          setStockLocationId('')
          setError(null)
          onOpenChange(false)
        },
        // The mutation hook leaves a 422 untoasted because a form usually
        // shows it beside the offending field. This dialog has no such
        // field — the reason lives on the server ("that item has no
        // unfulfilled quantity") — so it is rendered here or nowhere.
        onError: (mutationError) => {
          setError(
            mutationError instanceof Error ? mutationError.message : t('admin.errors.unexpected'),
          )
        },
      },
    )
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.fulfillments.create_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.fulfillments.create_description')}
          </DialogDescription>
        </DialogHeader>
        <DialogBody>
          <FieldGroup>
            {error && (
              <p className="text-base text-destructive" role="alert">
                {error}
              </p>
            )}

            <Field>
              <FieldLabel htmlFor="create-location">
                {t('admin.orders.detail.fulfillments.ships_from')}
              </FieldLabel>
              <Select
                items={locationOptions}
                value={stockLocationId}
                onValueChange={(value) => setStockLocationId(value as string)}
              >
                <SelectTrigger id="create-location">
                  <SelectValue placeholder={t('admin.common.select_placeholder')} />
                </SelectTrigger>
                <SelectContent>
                  {locationOptions.map((option) => (
                    <SelectItem key={option.value} value={option.value}>
                      {option.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </Field>

            <Field>
              <FieldLabel>{t('admin.orders.detail.fulfillments.create_items')}</FieldLabel>
              <QuantityPicker units={units} selection={selection} onChange={setSelection} />
            </Field>
          </FieldGroup>
        </DialogBody>
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
            {t('admin.actions.cancel')}
          </Button>
          <Button
            type="button"
            disabled={!stockLocationId || items.length === 0 || create.isPending}
            onClick={handleSubmit}
          >
            {create.isPending ? t('admin.actions.saving') : t('admin.actions.create')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

// Which transitions the workflows actually accept, so the card does not
// present an action that can only 422.
const CAN_SHIP = subsetOf(FULFILLMENT_STATUSES, ['unfulfilled'])
const CAN_CANCEL = subsetOf(FULFILLMENT_STATUSES, ['unfulfilled'])
const CAN_EDIT = subsetOf(FULFILLMENT_STATUSES, ['unfulfilled'])
// Receipt is confirmed after handover, never before.
const CAN_MARK_DELIVERED = subsetOf(FULFILLMENT_STATUSES, ['fulfilled'])
// Collected in store or downloaded: the customer gets no delivered email.
// Mirrors FulfillmentEmailSubscriber::NO_DELIVERED_EMAIL_TYPES in spree_emails.
const NO_DELIVERED_EMAIL = ['pickup', 'digital']

function FulfillmentRow({
  order,
  fulfillment,
  customFieldsSheet,
}: {
  order: Order
  fulfillment: Fulfillment
  customFieldsSheet: CustomFieldsSheet
}) {
  const productLink = useProductLink()
  const { t } = useTranslation()
  const { timezone } = useStore()
  const moneyLocale = useMoneyLocale()
  const confirm = useConfirm()
  const orderId = order.id
  const { cancel, markDelivered, buyLabel, refundLabel, deleteLabel } =
    useFulfillmentActions(orderId)

  const [editOpen, setEditOpen] = useState(false)
  const [splitOpen, setSplitOpen] = useState(false)
  const [deliveryOpen, setDeliveryOpen] = useState(false)
  const [editingDelivery, setEditingDelivery] = useState<Delivery | undefined>()
  const [uploadOpen, setUploadOpen] = useState(false)
  const [markDeliveredOpen, setMarkDeliveredOpen] = useState(false)
  const [fulfilling, setFulfilling] = useState(false)
  const metadataSheet = useMetadataSheet()

  const editable = CAN_EDIT.includes(fulfillment.status)
  const splittable = editable && unitsOf(fulfillment).length > 0
  // A draft is not a commitment yet — nothing has been agreed, so nothing can
  // ship. The backend refuses too; this just keeps the button honest.
  const shippable = CAN_SHIP.includes(fulfillment.status) && order.status !== 'draft'
  // Confirming receipt is the merchant's next move on a parcel that has gone
  // out, so it sits in the card rather than behind the menu. Adding tracking
  // joins it as the primary action while the number is still missing.
  const selectedRate = (fulfillment.delivery_rates ?? []).find(
    (rate) => rate.id === fulfillment.selected_delivery_rate_id,
  )
  const deliverable = CAN_MARK_DELIVERED.includes(fulfillment.status)
  // One primary action per page: the header's when it has one, and none of
  // several fulfillments stands out over the others.
  const primaryVariant =
    headerHasPrimaryAction(order) || (order.fulfillments ?? []).length > 1 ? 'outline' : 'default'
  const deliveries = fulfillment.deliveries ?? []
  // At most one label binds a parcel: the workflows refuse a second while one
  // is active, and a refunded one stays as history.
  const activeLabel = (fulfillment.labels ?? []).find((label) => label.status !== 'refunded')
  // The label leads, fulfilled follows: print the label, pack the box, hand
  // it over — so buying the label is offered before the parcel ships.
  const canBuyLabel = shippable && fulfillment.provider_generates_labels && !activeLabel
  // Merchants without a carrier account buy postage elsewhere and still need
  // the file and the cost on the parcel.
  const canUploadLabel = shippable && !activeLabel

  return (
    <FulfillmentPanel
      status={fulfillment.status}
      location={fulfillment.stock_location?.name}
      meta={
        fulfillment.fulfilled_at && (
          <span className="text-muted-foreground text-xs">
            <RelativeTime
              iso={fulfillment.fulfilled_at}
              prefix={t('admin.orders.detail.tracking.fulfilled_prefix')}
              fallback=""
              timezone={timezone}
            />
          </span>
        )
      }
      actions={
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            <Button variant="ghost" size="icon-xs">
              <EllipsisVerticalIcon className="size-4" />
              <span className="sr-only">{t('admin.actions.actions_menu')}</span>
            </Button>
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end">
            {editable && (
              <DropdownMenuItem onClick={() => setEditOpen(true)}>
                <PencilIcon className="size-4" />
                {t('admin.actions.edit')}
              </DropdownMenuItem>
            )}

            {splittable && (
              <DropdownMenuItem onClick={() => setSplitOpen(true)}>
                <SplitIcon className="size-4" />
                {t('admin.orders.detail.fulfillments.split')}
              </DropdownMenuItem>
            )}

            <DropdownMenuItem onClick={() => printPackingSlip(order, fulfillment, t, timezone)}>
              <PrinterIcon className="size-4" />
              {t('admin.orders.detail.fulfillments.print_packing_slip')}
            </DropdownMenuItem>

            <DropdownMenuItem
              onClick={() => {
                setEditingDelivery(undefined)
                setDeliveryOpen(true)
              }}
            >
              <TruckIcon className="size-4" />
              {t('admin.orders.detail.fulfillments.add_delivery')}
            </DropdownMenuItem>

            {canUploadLabel && (
              <DropdownMenuItem onClick={() => setUploadOpen(true)}>
                <TagIcon className="size-4" />
                {t('admin.orders.detail.fulfillments.upload_label')}
              </DropdownMenuItem>
            )}

            <CustomFieldsMenuItem
              sheet={customFieldsSheet}
              id={fulfillment.id}
              name={fulfillment.number}
            />

            <ViewMetadataMenuItem
              metadata={fulfillment.metadata}
              externalReferences={fulfillment.external_references}
              onClick={() =>
                metadataSheet.show(
                  fulfillment.metadata,
                  fulfillment.number,
                  fulfillment.external_references,
                )
              }
            />

            {CAN_CANCEL.includes(fulfillment.status) && (
              <>
                <DropdownMenuSeparator />
                <DropdownMenuItem
                  variant="destructive"
                  onClick={async () => {
                    if (
                      await confirm({
                        message: t('admin.orders.detail.confirm.cancel_shipment_message', {
                          number: fulfillment.number,
                        }),
                        variant: 'destructive',
                        confirmLabel: t('admin.orders.detail.confirm.cancel_shipment_confirm'),
                        cancelLabel: t('admin.orders.detail.confirm.cancel_shipment_dismiss'),
                      })
                    ) {
                      cancel.mutate(fulfillment.id)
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
      }
    >
      {/* A freight fulfillment awaiting a forwarder's quote costs zero until
          it arrives, and hiding the row would hide the very fact that a quote
          is still pending. */}
      {(fulfillment.delivery_method ||
        fulfillment.unpriced ||
        isPositiveMoney(fulfillment.cost)) && (
        <CardContent className="mx-5 px-0 flex items-center justify-between border-b border-border-subtle py-3.5 text-base">
          <span className="text-muted-foreground">
            {/* The selected rate names the carrier service that actually
                carries this parcel ("USPS GroundAdvantage"); the method is
                the account it was quoted through ("EasyPost"), which one
                carrier method fans out into many services. */}
            {selectedRate?.name ??
              fulfillment.delivery_method?.name ??
              t('admin.pages.orders.detail.no_delivery_method')}
          </span>
          <span>
            {fulfillment.unpriced ? (
              t('admin.orders.detail.fulfillments.quoted_after_review')
            ) : (
              <Money amount={fulfillment.cost} currency={order.currency} />
            )}
          </span>
        </CardContent>
      )}

      {activeLabel && !fulfilling && (
        <ShippingLabelRow
          label={activeLabel}
          isRefunding={refundLabel.isPending}
          onRefund={() =>
            refundLabel.mutate({ fulfillmentId: fulfillment.id, labelId: activeLabel.id })
          }
          onDelete={() =>
            deleteLabel.mutate({ fulfillmentId: fulfillment.id, labelId: activeLabel.id })
          }
        />
      )}

      {!fulfilling && <ShippingDocuments documents={fulfillment.documents} />}

      {!fulfilling && (
        <FulfillmentDeliveries
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          sendsDeliveredEmail={!NO_DELIVERED_EMAIL.includes(fulfillment.fulfillment_type)}
          deliveries={deliveries}
          onEdit={(delivery) => {
            setEditingDelivery(delivery)
            setDeliveryOpen(true)
          }}
        />
      )}

      {fulfilling ? (
        <FulfillmentFulfillForm
          order={order}
          fulfillment={fulfillment}
          onDone={() => setFulfilling(false)}
        />
      ) : (
        <>
          <FulfillmentItemList
            productLink={productLink}
            rows={withPriceSource(fulfillmentItemRows(fulfillment, order.items ?? []), order)}
          />

          {shippable && (
            <CardFooter className="justify-end gap-2 py-3.5">
              {canBuyLabel && (
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  disabled={buyLabel.isPending}
                  onClick={async () => {
                    // Buying a label charges the carrier account, so it gets
                    // an explicit yes even though nothing is destroyed.
                    if (
                      await confirm({
                        message: selectedRate
                          ? t('admin.orders.detail.fulfillments.buy_label_confirm_rate', {
                              rate: selectedRate.name,
                              cost: formatAmount(selectedRate.cost, order.currency, moneyLocale),
                            })
                          : t('admin.orders.detail.fulfillments.buy_label_confirm'),
                        confirmLabel: t('admin.orders.detail.fulfillments.buy_label'),
                      })
                    ) {
                      // Toasted here rather than on the hook: the same
                      // mutation backs the upload sheet, which shows its
                      // rejection inline. A button has nowhere to put one.
                      buyLabel.mutate(
                        { fulfillmentId: fulfillment.id },
                        {
                          onError: (mutationError) => {
                            toastManager.add({
                              type: 'error',
                              title:
                                mutationError instanceof Error
                                  ? mutationError.message
                                  : t('admin.errors.unexpected'),
                            })
                          },
                        },
                      )
                    }
                  }}
                >
                  <TagIcon data-icon="inline-start" />
                  {buyLabel.isPending
                    ? t('admin.actions.saving')
                    : t('admin.orders.detail.fulfillments.buy_label')}
                </Button>
              )}

              <Button
                type="button"
                size="sm"
                variant={primaryVariant}
                onClick={() => setFulfilling(true)}
              >
                <TruckIcon data-icon="inline-start" />
                {t('admin.orders.fulfill.action')}
              </Button>
            </CardFooter>
          )}

          {deliverable && (
            <CardFooter className="justify-end gap-2 py-3.5">
              <Button
                type="button"
                size="sm"
                variant={deliveries.length === 0 ? 'outline' : primaryVariant}
                disabled={markDelivered.isPending}
                onClick={() =>
                  NO_DELIVERED_EMAIL.includes(fulfillment.fulfillment_type)
                    ? markDelivered.mutate({ fulfillmentId: fulfillment.id, notifyCustomer: false })
                    : setMarkDeliveredOpen(true)
                }
              >
                <PackageCheckIcon data-icon="inline-start" />
                {t('admin.orders.detail.fulfillments.mark_delivered')}
              </Button>

              <Button
                type="button"
                size="sm"
                variant={deliveries.length === 0 ? primaryVariant : 'outline'}
                onClick={() => {
                  setEditingDelivery(undefined)
                  setDeliveryOpen(true)
                }}
              >
                <PlusIcon data-icon="inline-start" />
                {t('admin.orders.detail.fulfillments.add_tracking')}
              </Button>
            </CardFooter>
          )}
        </>
      )}

      {editOpen && (
        <FulfillmentEditDialog
          order={order}
          fulfillment={fulfillment}
          open={editOpen}
          onOpenChange={setEditOpen}
        />
      )}

      {splitOpen && (
        <SplitFulfillmentDialog
          orderId={orderId}
          fulfillment={fulfillment}
          open={splitOpen}
          onOpenChange={setSplitOpen}
        />
      )}

      {markDeliveredOpen && (
        <FulfillmentMarkDeliveredDialog
          checkboxId={`mark-delivered-notify-${fulfillment.id}`}
          open={markDeliveredOpen}
          onOpenChange={setMarkDeliveredOpen}
          pending={markDelivered.isPending}
          onConfirm={(notifyCustomer) =>
            markDelivered.mutate(
              { fulfillmentId: fulfillment.id, notifyCustomer },
              { onSuccess: () => setMarkDeliveredOpen(false) },
            )
          }
        />
      )}

      {deliveryOpen && (
        <FulfillmentDeliveryDialog
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          delivery={editingDelivery}
          open={deliveryOpen}
          onOpenChange={(open) => {
            setDeliveryOpen(open)
            if (!open) setEditingDelivery(undefined)
          }}
        />
      )}

      {uploadOpen && (
        <FulfillmentLabelUploadDialog
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          currency={order.currency}
          open={uploadOpen}
          onOpenChange={setUploadOpen}
        />
      )}

      {metadataSheet.sheet}
    </FulfillmentPanel>
  )
}

/**
 * The chrome every fulfillment panel shares: a status badge, where it ships
 * from, and the items in it.
 *
 * A draft order has no `Fulfillment` record yet — no id, no location, nothing
 * to act on — so the two callers pass what they have rather than one of them
 * inventing a record. What they do share is how it looks.
 */
/**
 * Units nobody has put into a fulfillment yet. Reads like a fulfillment group
 * so the eye can compare it against the real ones, minus the status and number
 * it does not have.
 */
function UnfulfilledItems({
  rows,
  order,
  canCreate,
}: {
  rows: FulfillmentItemRow[]
  order: Order
  canCreate: boolean
}) {
  const productLink = useProductLink()
  const { t } = useTranslation()
  const totalUnits = rows.reduce((sum, row) => sum + row.quantity, 0)

  // Deliberately not a FulfillmentPanel: these units have no fulfillment, and
  // borrowing the panel's status badge and location slot made them read as a
  // record that already exists. What the operator needs to see is that
  // something is owed and nothing is carrying it yet.
  return (
    <div className="flex flex-col gap-2 rounded-card border border-border border-dashed px-5 py-4">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <span className="font-medium text-base">
          {t('admin.orders.detail.fulfillments.awaiting_fulfillment', { count: totalUnits })}
        </span>
        <span className="text-muted-foreground text-xs">
          {canCreate
            ? t('admin.orders.detail.fulfillments.awaiting_hint')
            : t('admin.orders.detail.fulfillments.awaiting_hint_draft')}
        </span>
      </div>

      <FulfillmentItemList productLink={productLink} rows={withPriceSource(rows, order)} />
    </div>
  )
}

/**
 * The order's items for a caller who may not read fulfillments. The order
 * arrives without them, so grouping by fulfillment would show every unit as
 * unshipped; this lists what was bought and nothing about shipping it.
 */
export function OrderItemsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const productLink = useProductLink()
  const rows = unfulfilledItemRows(order.items ?? [], [])

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>{t('admin.pages.orders.detail.section_items')}</SectionTitle>
      </SectionHeader>
      <Card>
        <CardContent>
          <FulfillmentItemList productLink={productLink} rows={withPriceSource(rows, order)} />
        </CardContent>
      </Card>
    </Section>
  )
}

/**
 * Fulfillments on an order, editable while they are still open: which priced
 * service carries them, where they ship from, and how the units are grouped.
 * Once shipped or canceled they read back flat, since the backend refuses the
 * writes anyway.
 *
 * Each group lists the items it carries, so a multi-fulfillment order says
 * which goods went where rather than leaving that to be inferred from a
 * separate basket-wide list.
 */
export function FulfillmentsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const [createOpen, setCreateOpen] = useState(false)

  const fulfillments = order.fulfillments ?? []
  const lineItems = order.items ?? []
  const unfulfilled = unfulfilledItemRows(lineItems, fulfillments)
  const customFieldsSheet = useCustomFieldsSheet('fulfillment', {
    enabled: fulfillments.length > 0,
  })

  // Manual creation is a completed-order operation: Fulfillments::Create
  // rejects it otherwise ("Fulfillments can only be created manually on
  // completed orders"). And it is only for units no fulfillment has claimed —
  // once everything is allocated, rearranging lives on each fulfillment's
  // Split action, not here.
  const canCreate = !!order.completed_at && unfulfilled.length > 0

  const groupCount = fulfillments.length + (unfulfilled.length > 0 ? 1 : 0)

  return (
    <>
      <Section>
        <SectionHeader>
          <SectionTitle tint="orange">
            <TruckIcon className="size-4" />
            {t('admin.pages.orders.detail.section_fulfillments')}
            {groupCount > 0 && <Badge variant="outline">{groupCount}</Badge>}
          </SectionTitle>
          <SectionActions className="flex items-center gap-2">
            {/* A single fulfillment in the same state already says it on its card. */}
            {order.fulfillment_status &&
              !(groupCount === 1 && fulfillments[0]?.status === order.fulfillment_status) && (
                <StatusBadge
                  status={order.fulfillment_status}
                  label={translatedLabel(
                    'admin.orders.fulfillment_statuses',
                    order.fulfillment_status,
                  )}
                />
              )}
            {canCreate && (
              <Button size="sm" variant="outline" onClick={() => setCreateOpen(true)}>
                <PlusIcon data-icon="inline-start" />
                {t('admin.orders.detail.fulfillments.create_title')}
              </Button>
            )}
          </SectionActions>
        </SectionHeader>
        {groupCount === 0 ? (
          <Card>
            <CardContent>
              <p className="text-base text-muted-foreground">
                {t('admin.orders.detail.fulfillments.empty')}
              </p>
            </CardContent>
          </Card>
        ) : (
          <div className="flex flex-col gap-4">
            {unfulfilled.length > 0 && (
              <UnfulfilledItems rows={unfulfilled} order={order} canCreate={canCreate} />
            )}
            {fulfillments.map((fulfillment) => (
              <FulfillmentRow
                key={fulfillment.id}
                order={order}
                fulfillment={fulfillment}
                customFieldsSheet={customFieldsSheet}
              />
            ))}
          </div>
        )}
      </Section>

      {createOpen && (
        <CreateFulfillmentDialog order={order} open={createOpen} onOpenChange={setCreateOpen} />
      )}
      {customFieldsSheet.sheet}
    </>
  )
}
