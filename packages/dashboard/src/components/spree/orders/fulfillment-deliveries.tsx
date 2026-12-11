import type { Delivery } from '@spree/admin-sdk'
import {
  Button,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
  Item,
  ItemActions,
  ItemContent,
  ItemTitle,
  StatusBadge,
  useConfirm,
} from '@spree/dashboard-ui'
import { EllipsisVerticalIcon, PackageCheckIcon, PencilIcon, TrashIcon } from 'lucide-react'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useFulfillmentActions } from '../../../hooks/use-fulfillments'
import { FulfillmentMarkDeliveredDialog } from './fulfillment-mark-delivered-dialog'

/**
 * The tracked consignments of one parcel. A parcel usually has one, but three
 * boxes or a freight PRO number covering a pallet are the same shape, and each
 * travels on its own carrier status.
 */
export function FulfillmentDeliveries({
  orderId,
  fulfillmentId,
  sendsDeliveredEmail,
  deliveries,
  onEdit,
}: {
  orderId: string
  fulfillmentId: string
  /** Whether completing the parcel emails the customer, so it asks first. */
  sendsDeliveredEmail: boolean
  deliveries: Delivery[]
  onEdit: (delivery: Delivery) => void
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { deleteDelivery, markDeliveryDelivered } = useFulfillmentActions(orderId)
  // The last consignment to arrive completes the parcel, which is what emails
  // the customer — so that one asks, like Mark as delivered does.
  const [confirmingId, setConfirmingId] = useState<string | null>(null)
  const openCount = deliveries.filter((delivery) => delivery.status !== 'delivered').length

  if (deliveries.length === 0) return null

  const markArrived = (deliveryId: string, notifyCustomer?: boolean) =>
    markDeliveryDelivered.mutate(
      { fulfillmentId, deliveryId, notifyCustomer },
      { onSuccess: () => setConfirmingId(null) },
    )

  return (
    <>
      {/* Inset like the card's other sections, so the rules stop short of its edges. */}
      <ul className="mx-4 divide-y divide-border-subtle border-border-subtle border-b">
        {deliveries.map((delivery) => (
          <li key={delivery.id}>
            <Item className="flex-nowrap gap-2 rounded-none border-0 px-0 py-3.5">
              <ItemContent className="min-w-0">
                <ItemTitle className="w-full flex-wrap overflow-visible font-normal">
                  <span className="text-muted-foreground">
                    {delivery.carrier_name ?? t('admin.orders.detail.tracking.prefix')}:
                  </span>
                  {delivery.tracking_url ? (
                    <a
                      href={delivery.tracking_url}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="truncate link"
                    >
                      {delivery.tracking_number}
                    </a>
                  ) : (
                    <span className="truncate">{delivery.tracking_number}</span>
                  )}
                  <StatusBadge
                    status={delivery.status}
                    label={t(`admin.orders.detail.fulfillments.carrier_status_${delivery.status}`)}
                  />
                </ItemTitle>
              </ItemContent>

              <ItemActions>
                <DropdownMenu>
                  <DropdownMenuTrigger asChild>
                    <Button variant="ghost" size="icon-xs">
                      <EllipsisVerticalIcon className="size-4" />
                      <span className="sr-only">{t('admin.actions.actions_menu')}</span>
                    </Button>
                  </DropdownMenuTrigger>
                  <DropdownMenuContent align="end">
                    {delivery.status !== 'delivered' && (
                      <DropdownMenuItem
                        disabled={markDeliveryDelivered.isPending}
                        onClick={() =>
                          sendsDeliveredEmail && openCount === 1
                            ? setConfirmingId(delivery.id)
                            : markArrived(delivery.id)
                        }
                      >
                        <PackageCheckIcon className="size-4" />
                        {t('admin.orders.detail.fulfillments.mark_delivery_delivered')}
                      </DropdownMenuItem>
                    )}

                    <DropdownMenuItem onClick={() => onEdit(delivery)}>
                      <PencilIcon className="size-4" />
                      {t('admin.actions.edit')}
                    </DropdownMenuItem>

                    {/* Two consignments are not removable: one a label minted, since
                        the label is the record of what was bought and refunding it
                        is the way out; and one that arrived, since its arrival is
                        what the returns window counts from. The server refuses
                        both; this keeps the menu honest. */}
                    {!delivery.shipping_label_id && delivery.status !== 'delivered' && (
                      <>
                        <DropdownMenuSeparator />
                        <DropdownMenuItem
                          variant="destructive"
                          onClick={async () => {
                            if (
                              await confirm({
                                message: t(
                                  'admin.orders.detail.fulfillments.confirm_delete_delivery',
                                  { number: delivery.tracking_number },
                                ),
                                variant: 'destructive',
                                confirmLabel: t('admin.actions.delete'),
                              })
                            ) {
                              deleteDelivery.mutate({ fulfillmentId, deliveryId: delivery.id })
                            }
                          }}
                        >
                          <TrashIcon className="size-4" />
                          {t('admin.actions.delete')}
                        </DropdownMenuItem>
                      </>
                    )}
                  </DropdownMenuContent>
                </DropdownMenu>
              </ItemActions>
            </Item>
          </li>
        ))}
      </ul>

      {confirmingId && (
        <FulfillmentMarkDeliveredDialog
          checkboxId={`mark-arrived-notify-${confirmingId}`}
          open
          onOpenChange={(open) => !open && setConfirmingId(null)}
          pending={markDeliveryDelivered.isPending}
          onConfirm={(notifyCustomer) => markArrived(confirmingId, notifyCustomer)}
        />
      )}
    </>
  )
}
