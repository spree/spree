import { AddressFormDialog, formatStoreDateTime, SummaryRow } from '@spree/dashboard-core'
import {
  AddressBlock,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardSection,
  CardSections,
  CardTitle,
  CurrencyLabel,
  Separator,
} from '@spree/dashboard-ui'
import { PencilIcon } from '@spree/dashboard-ui/icons'
import type { Order, OrderAddressParams } from '@spree/seller-sdk'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../../api-client'
import { useOrderMutation } from '../../hooks/use-order'
import { useStoreTimezone } from '../../hooks/use-store-timezone'

type AddressType = 'shipping_address' | 'billing_address'

/**
 * When the order was placed or canceled, and its currency. Dates are in the
 * marketplace's time zone, not the browser's: a seller trading away from the
 * marketplace would otherwise see an order fall on the wrong day.
 */
export function OrderDetailsCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const timezone = useStoreTimezone()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('orders.details.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col">
        {/* Keyed on the status: a resumed order keeps its cancellation date. */}
        {order.status === 'canceled' && order.canceled_at && (
          <>
            <SummaryRow
              label={t('orders.summary.canceled_at')}
              value={formatStoreDateTime(order.canceled_at, timezone)}
            />
            {order.cancel_reason_name && (
              <SummaryRow
                label={t('orders.summary.cancel_reason')}
                value={order.cancel_reason_name}
              />
            )}
            {order.cancel_note && (
              <SummaryRow label={t('orders.summary.cancel_note')} value={order.cancel_note} />
            )}
            <Separator />
          </>
        )}
        <SummaryRow
          label={t('admin.fields.created_at.label')}
          value={formatStoreDateTime(order.created_at, timezone)}
        />
        {order.completed_at && (
          <SummaryRow
            label={t('admin.fields.completed_at.label')}
            value={formatStoreDateTime(order.completed_at, timezone)}
          />
        )}
        <SummaryRow
          label={t('admin.fields.currency.label')}
          value={<CurrencyLabel code={order.currency} />}
        />
      </CardContent>
    </Card>
  )
}

/**
 * Where the parcel goes and who the invoice is for, and correcting either.
 *
 * The seller is merchant of record for their own child order, so a delivery
 * address the buyer got wrong is theirs to fix and the invoice address is
 * what they bill against.
 *
 * No email address: a seller reaching the customer about a delivery has the
 * phone on the shipping address, and an email is the one contact detail that
 * would let a marketplace's customer be taken off it.
 */
export function OrderCustomerCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const [editing, setEditing] = useState<AddressType | null>(null)

  const save = useOrderMutation(order.id, (params: { type: string; address: OrderAddressParams }) =>
    sellerClient().orders.address(order.id, { [params.type]: params.address }),
  )

  const editButton = (type: AddressType, label: string) =>
    !order.canceled_at && (
      <Button
        type="button"
        variant="ghost"
        size="icon-sm"
        onClick={() => setEditing(type)}
        aria-label={label}
      >
        <PencilIcon className="size-4" />
      </Button>
    )

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>{t('orders.customer.title')}</CardTitle>
        </CardHeader>
        <CardSections>
          <CardSection
            title={t('orders.shipping_address')}
            action={editButton('shipping_address', t('orders.address_edit.shipping_title'))}
          >
            <AddressBlock address={order.shipping_address} />
          </CardSection>
          <CardSection
            title={t('orders.billing_address')}
            action={editButton('billing_address', t('orders.address_edit.billing_title'))}
          >
            <AddressBlock
              address={order.shipping_eq_billing_address ? null : order.billing_address}
              emptyText={
                order.shipping_eq_billing_address ? t('orders.billing_same_as_shipping') : undefined
              }
            />
          </CardSection>
        </CardSections>
      </Card>

      {/* Mounted only while open, so the form seeds from the address as it is
          now rather than freezing at first render. */}
      {editing && (
        <AddressFormDialog
          title={
            editing === 'shipping_address'
              ? t('orders.address_edit.shipping_title')
              : t('orders.address_edit.billing_title')
          }
          address={editing === 'shipping_address' ? order.shipping_address : order.billing_address}
          open
          onOpenChange={(open) => !open && setEditing(null)}
          onSave={(address) =>
            save.mutate(
              { type: editing, address },
              // Kept open on failure so the entered address is not lost.
              { onSuccess: () => setEditing(null) },
            )
          }
          isPending={save.isPending}
        />
      )}
    </>
  )
}
