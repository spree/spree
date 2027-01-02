import { FULFILLMENT_STATUSES, subsetOf } from '@spree/core'
import {
  type FulfillmentItemRow,
  fulfillmentItemRows,
  GONE_STATUSES,
  LineItemCustomFields,
} from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  CardFooter,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
  FulfillmentItemList,
  type FulfillmentItemRowData,
  FulfillmentPanel,
  RelativeTime,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  StatusBadge,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  EllipsisVerticalIcon,
  PencilIcon,
  PlusIcon,
  PrinterIcon,
  SplitIcon,
  TagIcon,
  TruckIcon,
  XCircleIcon,
} from '@spree/dashboard-ui/icons'
import type { Delivery, Fulfillment, Order } from '@spree/seller-sdk'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useFulfillmentActions } from '../../hooks/use-fulfillments'
import { useStoreTimezone } from '../../hooks/use-store-timezone'
import { printPackingSlip } from '../../lib/packing-slip'
import { FulfillmentDeliveries } from './fulfillment-deliveries'
import { FulfillmentDeliveryDialog } from './fulfillment-delivery-dialog'
import { FulfillmentEditDialog } from './fulfillment-edit-dialog'
import { FulfillmentFulfillForm } from './fulfillment-fulfill-form'
import { FulfillmentLabelUploadDialog } from './fulfillment-label-upload-dialog'
import { FulfillmentSplitDialog } from './fulfillment-split-dialog'
import { ShippingLabelRow } from './shipping-label-row'
import { useProductLink } from './use-product-link'

// A parcel that has not gone out is the only one still to ship or cancel.
// Reading these off "not unfulfilled" once badged a canceled parcel as a
// success.
const CAN_SHIP = subsetOf(FULFILLMENT_STATUSES, ['unfulfilled'])
const CAN_CANCEL = subsetOf(FULFILLMENT_STATUSES, ['unfulfilled'])

/**
 * What the buyer wrote on each line (an engraving, a gift note), under the
 * line it belongs to, so the parcel is packed as ordered. Read-only.
 */
function withLineDetails(
  rows: FulfillmentItemRow[],
  order: Order,
  timezone: string,
): FulfillmentItemRowData[] {
  const byId = new Map((order.items ?? []).map((item) => [item.id, item]))

  return rows.map((row) => {
    const fields = row.lineItem ? byId.get(row.lineItem.id)?.custom_fields : undefined
    return fields?.length
      ? { ...row, details: <LineItemCustomFields fields={fields} timezone={timezone} /> }
      : row
  })
}

/** Every parcel owed on this order, and what the seller can do with each. */
export function FulfillmentsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const fulfillments = order.fulfillments ?? []

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="orange">
          <TruckIcon className="size-4" />
          {t('orders.fulfillments.title')}
          {fulfillments.length > 0 && <Badge variant="outline">{fulfillments.length}</Badge>}
        </SectionTitle>
        <SectionActions>
          {/* A single parcel in the same state already says it on its card. */}
          {order.fulfillment_status &&
            !(fulfillments.length === 1 && fulfillments[0].status === order.fulfillment_status) && (
              <StatusBadge
                status={order.fulfillment_status}
                label={t(`orders.fulfillment_statuses.${order.fulfillment_status}`, {
                  defaultValue: order.fulfillment_status,
                })}
              />
            )}
        </SectionActions>
      </SectionHeader>

      {fulfillments.length === 0 ? (
        <Card>
          <CardContent>
            <p className="text-base text-muted-foreground">{t('orders.fulfillments.empty')}</p>
          </CardContent>
        </Card>
      ) : (
        <div className="flex flex-col gap-4">
          {fulfillments.map((fulfillment) => (
            <FulfillmentRow key={fulfillment.id} order={order} fulfillment={fulfillment} />
          ))}
        </div>
      )}
    </Section>
  )
}

function FulfillmentRow({ order, fulfillment }: { order: Order; fulfillment: Fulfillment }) {
  const productLink = useProductLink()
  const timezone = useStoreTimezone()
  const orderId = order.id
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { cancel } = useFulfillmentActions(orderId)

  const [fulfilling, setFulfilling] = useState(false)
  const [deliveryOpen, setDeliveryOpen] = useState(false)
  const [editingDelivery, setEditingDelivery] = useState<Delivery | undefined>()
  const [labelOpen, setLabelOpen] = useState(false)
  const [editOpen, setEditOpen] = useState(false)
  const [splitOpen, setSplitOpen] = useState(false)

  const status = fulfillment.status ?? ''
  // None of several parcels stands out over the others.
  const primaryVariant = (order.fulfillments ?? []).length > 1 ? 'outline' : 'default'
  const shippable = CAN_SHIP.includes(status)
  const cancelable = CAN_CANCEL.includes(status)
  const splittable = shippable && (fulfillment.fulfillment_items?.length ?? 0) > 0
  const deliveries = fulfillment.deliveries ?? []
  // At most one label binds a parcel: the workflows refuse a second while one
  // is active, and a refunded one stays as history.
  const activeLabel = (fulfillment.labels ?? []).find((label) => label.status !== 'refunded')
  // A seller buys postage elsewhere and uploads it, so the slot is offered
  // only while the parcel has no label and has not gone out.
  const canUploadLabel = shippable && !activeLabel

  async function handleCancel() {
    const ok = await confirm({
      title: t('orders.fulfillments.cancel_title', { number: fulfillment.number }),
      message: t('orders.fulfillments.cancel_message'),
      variant: 'destructive',
      confirmLabel: t('orders.fulfillments.cancel'),
    })
    if (!ok) return
    cancel.mutate(fulfillment.id)
  }

  return (
    <FulfillmentPanel
      status={status}
      statusLabel={t(`orders.fulfillment_statuses.${status}`, { defaultValue: status })}
      location={fulfillment.stock_location_name}
      meta={
        fulfillment.fulfilled_at && (
          <span className="text-muted-foreground text-xs">
            <RelativeTime
              iso={fulfillment.fulfilled_at}
              prefix={t('orders.fulfillments.fulfilled_prefix')}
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
            {shippable && (
              <DropdownMenuItem onClick={() => setEditOpen(true)}>
                <PencilIcon className="size-4" />
                {t('admin.actions.edit')}
              </DropdownMenuItem>
            )}
            {splittable && (
              <DropdownMenuItem onClick={() => setSplitOpen(true)}>
                <SplitIcon className="size-4" />
                {t('orders.fulfillments.split')}
              </DropdownMenuItem>
            )}
            <DropdownMenuItem onClick={() => printPackingSlip(order, fulfillment, t, timezone)}>
              <PrinterIcon className="size-4" />
              {t('orders.fulfillments.print_packing_slip')}
            </DropdownMenuItem>
            <DropdownMenuItem
              onClick={() => {
                setEditingDelivery(undefined)
                setDeliveryOpen(true)
              }}
            >
              <TruckIcon className="size-4" />
              {t('orders.fulfillments.add_delivery')}
            </DropdownMenuItem>
            {canUploadLabel && (
              <DropdownMenuItem onClick={() => setLabelOpen(true)}>
                <TagIcon className="size-4" />
                {t('orders.fulfillments.upload_label')}
              </DropdownMenuItem>
            )}
            {cancelable && (
              <>
                <DropdownMenuSeparator />
                <DropdownMenuItem
                  variant="destructive"
                  disabled={cancel.isPending}
                  onClick={handleCancel}
                >
                  <XCircleIcon className="size-4" />
                  {t('orders.fulfillments.cancel')}
                </DropdownMenuItem>
              </>
            )}
          </DropdownMenuContent>
        </DropdownMenu>
      }
    >
      {fulfillment.delivery_method_name && (
        <CardContent className="mx-5 px-0 flex items-center justify-between border-border-subtle border-b py-3.5 text-base">
          <span className="text-muted-foreground">{fulfillment.delivery_method_name}</span>
        </CardContent>
      )}

      {activeLabel && !fulfilling && (
        <ShippingLabelRow
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          fulfillmentNumber={fulfillment.number}
          label={activeLabel}
        />
      )}

      {!fulfilling && (
        <FulfillmentDeliveries
          orderId={orderId}
          fulfillmentId={fulfillment.id}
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
            rows={withLineDetails(
              fulfillmentItemRows(fulfillment, order.items ?? []),
              order,
              timezone,
            )}
          />

          {shippable && (
            <CardFooter className="justify-end gap-2 py-3.5">
              <Button
                type="button"
                size="sm"
                variant={primaryVariant}
                onClick={() => setFulfilling(true)}
              >
                <TruckIcon data-icon="inline-start" />
                {t('orders.fulfill')}
              </Button>
            </CardFooter>
          )}

          {GONE_STATUSES.includes(status) && deliveries.length === 0 && (
            <CardFooter className="justify-end gap-2 py-3.5">
              <Button
                type="button"
                size="sm"
                variant={primaryVariant}
                onClick={() => {
                  setEditingDelivery(undefined)
                  setDeliveryOpen(true)
                }}
              >
                <PlusIcon data-icon="inline-start" />
                {t('orders.fulfillments.add_tracking')}
              </Button>
            </CardFooter>
          )}
        </>
      )}

      {/* Mounted only while open, so each form seeds from the parcel as it is
          now. Left mounted, their defaults froze at first render — and after
          shipping, an edit would open empty and save that emptiness over a
          real number. */}
      {deliveryOpen && (
        <FulfillmentDeliveryDialog
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          delivery={editingDelivery}
          open
          onOpenChange={(next) => {
            setDeliveryOpen(next)
            if (!next) setEditingDelivery(undefined)
          }}
        />
      )}
      {editOpen && (
        <FulfillmentEditDialog
          orderId={orderId}
          fulfillment={fulfillment}
          open
          onOpenChange={setEditOpen}
        />
      )}
      {labelOpen && (
        <FulfillmentLabelUploadDialog
          orderId={orderId}
          fulfillmentId={fulfillment.id}
          currency={order.currency}
          open
          onOpenChange={setLabelOpen}
        />
      )}
      {splittable && (
        <FulfillmentSplitDialog
          orderId={orderId}
          fulfillment={fulfillment}
          open={splitOpen}
          onOpenChange={setSplitOpen}
        />
      )}
    </FulfillmentPanel>
  )
}
