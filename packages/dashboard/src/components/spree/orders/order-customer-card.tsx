import type { Address, Customer, Order } from '@spree/admin-sdk'
import { AddressFormDialog, type AddressParams, adminClient, useStore } from '@spree/dashboard-core'
import {
  AddressBlock,
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardTitle,
  toastManager,
} from '@spree/dashboard-ui'
import { CopyIcon, PencilIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderMutation } from '../../../hooks/use-order'
import { customerDisplayName } from '../../../lib/erased-customer'
import { EmailLink } from '../email-link'
import { OrderCustomerForm } from './order-customer-form'

type AddressType = 'shipping_address' | 'billing_address'

/**
 * Who the order is for and where it is going. The only place a placed order's
 * addresses can be changed, so each save writes straight through rather than
 * waiting for a page-level submit.
 */
export function CustomerCard({
  order,
  purchaseOrder,
}: {
  order: Order
  /** The buyer's purchase order, shown under who bought. */
  purchaseOrder?: ReactNode
}) {
  const { t } = useTranslation()
  const orderId = order.id
  const customer = order.customer
  const shippingAddress = order.shipping_address
  const billingSameAsShipping = order.shipping_eq_billing_address
  const [editAddress, setEditAddress] = useState<AddressType | null>(null)
  const [editCustomer, setEditCustomer] = useState(false)

  const showError = (error: unknown) =>
    toastManager.add({
      type: 'error',
      title:
        error instanceof Error ? error.message : t('admin.orders.errors.failed_to_update_address'),
    })

  const addressMutation = useOrderMutation(
    orderId,
    (params: { type: AddressType; address: AddressParams }) =>
      adminClient.orders.update(orderId, { [params.type]: params.address }),
  )
  const sameAsShippingMutation = useOrderMutation(orderId, () =>
    adminClient.orders.update(orderId, { use_shipping: true }),
  )

  // One card: the customer and both addresses read as one answer to "who is
  // this for", and a missing address no longer costs a whole card.
  return (
    <>
      <PurchaseCustomerCard
        customer={customer}
        email={order.email}
        company={
          order.company_id ? { id: order.company_id, name: order.company_name ?? '' } : undefined
        }
        purchaseOrder={purchaseOrder}
        shippingAddress={shippingAddress}
        billingAddress={order.billing_address}
        billingSameAsShipping={billingSameAsShipping}
        headerAction={
          <Button
            variant="ghost"
            size="icon-sm"
            onClick={() => setEditCustomer((editing) => !editing)}
            aria-label={t('admin.orders.detail.customer_edit.title')}
          >
            <PencilIcon className="size-4" />
          </Button>
        }
        customerContent={
          editCustomer ? (
            <OrderCustomerForm order={order} onDone={() => setEditCustomer(false)} />
          ) : undefined
        }
        addressAction={(type) => (
          <Button
            variant="ghost"
            size="icon-sm"
            onClick={() => setEditAddress(type)}
            aria-label={
              type === 'shipping_address'
                ? t('admin.orders.detail.address_edit.shipping_title')
                : t('admin.orders.detail.address_edit.billing_title')
            }
          >
            <PencilIcon className="size-4" />
          </Button>
        )}
        billingFooter={
          shippingAddress &&
          !billingSameAsShipping && (
            <Button
              variant="outline"
              size="sm"
              className="mt-2 self-start"
              disabled={sameAsShippingMutation.isPending}
              onClick={() => sameAsShippingMutation.mutate(undefined, { onError: showError })}
            >
              <CopyIcon className="size-4" />
              {t('admin.orders.detail.address_edit.billing_same_as_shipping')}
            </Button>
          )
        }
      />

      {editAddress && (
        <AddressFormDialog
          title={
            editAddress === 'shipping_address'
              ? t('admin.orders.detail.address_edit.shipping_title')
              : t('admin.orders.detail.address_edit.billing_title')
          }
          address={editAddress === 'shipping_address' ? shippingAddress : order.billing_address}
          open={!!editAddress}
          onOpenChange={(open) => !open && setEditAddress(null)}
          onSave={(address) =>
            addressMutation.mutate(
              { type: editAddress, address },
              {
                onSuccess: () => setEditAddress(null),
                // The dialog stays open on failure so the entered address is
                // not lost and can be corrected and resubmitted.
                onError: showError,
              },
            )
          }
          isPending={addressMutation.isPending}
        />
      )}
    </>
  )
}

/**
 * Who a purchase is for and where it goes: the customer, or the email a guest
 * gave, then both addresses. Display only; the order page passes its edit
 * controls through the action props, and the cart page passes none.
 */
export function PurchaseCustomerCard({
  customer,
  email,
  company,
  purchaseOrder,
  shippingAddress,
  billingAddress,
  billingSameAsShipping,
  headerAction,
  customerContent,
  addressAction,
  billingFooter,
  children,
}: {
  customer?: Customer | null
  email: string | null
  /** The company the purchase is for, when a company buys. */
  company?: { id: string; name: string }
  purchaseOrder?: ReactNode
  shippingAddress?: Address | null
  billingAddress?: Address | null
  billingSameAsShipping: boolean
  headerAction?: ReactNode
  /** Shown in place of the customer, such as a form that changes them. */
  customerContent?: ReactNode
  addressAction?: (type: AddressType) => ReactNode
  billingFooter?: ReactNode
  /** Further sections, under the addresses. */
  children?: ReactNode
}) {
  const { t } = useTranslation()
  const { storeId } = useStore()

  const addressHeading = (type: AddressType, label: string) => (
    <div className="flex items-center justify-between gap-2">
      <h3 className="text-base font-medium">{label}</h3>
      {addressAction?.(type)}
    </div>
  )

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.orders.detail.section_customer')}</CardTitle>
        {headerAction && <CardAction>{headerAction}</CardAction>}
      </CardHeader>
      <CardContent className="flex flex-col divide-y divide-border-subtle text-base [&>section]:py-3 [&>section:first-child]:pt-0 [&>section:last-child]:pb-0">
        <section className="flex flex-col gap-1">
          {customerContent ??
            (customer ? (
              <>
                <Link
                  to={'/$storeId/customers/$customerId' as string}
                  params={{ storeId, customerId: customer.id }}
                  className="link font-medium"
                >
                  {customerDisplayName(customer, t('admin.customers.erased.name'))}
                </Link>
                <EmailLink
                  email={customer.email}
                  anonymized={customer.anonymized}
                  className="break-words text-foreground"
                />
                {customer.phone && !customer.anonymized && <span>{customer.phone}</span>}
                <span className="text-muted-foreground">
                  {t('admin.orders.detail.customer_orders', { count: customer.orders_count })}
                </span>
              </>
            ) : email ? (
              <>
                <EmailLink email={email} className="break-words" />
                <span className="text-muted-foreground">
                  {t('admin.orders.detail.guest_customer')}
                </span>
              </>
            ) : (
              <span className="text-muted-foreground">{t('admin.orders.detail.no_customer')}</span>
            ))}
        </section>

        {company && (
          <section className="flex flex-col gap-1">
            <h3 className="text-base font-medium">{t('admin.fields.company.label')}</h3>
            <Link
              to={'/$storeId/companies/$companyId' as string}
              params={{ storeId, companyId: company.id }}
              className="link"
            >
              {company.name}
            </Link>
          </section>
        )}

        {purchaseOrder}

        <section className="flex flex-col gap-1">
          {addressHeading(
            'shipping_address',
            t('admin.pages.orders.detail.section_shipping_address'),
          )}
          <AddressBlock address={shippingAddress} />
        </section>

        <section className="flex flex-col gap-1">
          {addressHeading(
            'billing_address',
            t('admin.pages.orders.detail.section_billing_address'),
          )}
          <AddressBlock
            address={billingSameAsShipping ? null : billingAddress}
            emptyText={
              billingSameAsShipping
                ? t('admin.orders.detail.address_edit.billing_same_as_shipping')
                : undefined
            }
          />
          {billingFooter}
        </section>

        {children}
      </CardContent>
    </Card>
  )
}
