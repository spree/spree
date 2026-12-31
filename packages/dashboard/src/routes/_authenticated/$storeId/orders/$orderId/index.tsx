import { isPositiveMoney, isZeroMoney } from '@spree/core'
import {
  OrderDocumentsCard,
  RecordMetadataCard,
  Slot,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import { ErrorState, ResourceLayout } from '@spree/dashboard-ui'
import { createFileRoute } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  BusinessEntityNotice,
  useBusinessEntityIncomplete,
} from '../../../../../components/spree/business-entity-notice'
import {
  CustomFieldsInlineCard,
  EditableApiCustomFieldsProvider,
} from '../../../../../components/spree/custom-fields/custom-fields-inline'
import { EnterprisePreviewNote } from '../../../../../components/spree/enterprise-upsell'
import { OrderDigitalLinksCard } from '../../../../../components/spree/order-digital-links-card'
import { OrderIssuedGiftCardsCard } from '../../../../../components/spree/order-issued-gift-cards-card'
import {
  FulfillmentsCard,
  OrderItemsCard,
} from '../../../../../components/spree/orders/fulfillments-card'
import {
  FeesCard,
  OrderDiscountsCard,
  TaxLinesCard,
} from '../../../../../components/spree/orders/order-adjustments-cards'
import { OrderAgentCard } from '../../../../../components/spree/orders/order-agent-card'
import { CommissionLinesCard } from '../../../../../components/spree/orders/order-commission-lines-card'
import { CustomerCard } from '../../../../../components/spree/orders/order-customer-card'
import { DiscountsCard } from '../../../../../components/spree/orders/order-discounts-sidebar-card'
import { OrderExtras } from '../../../../../components/spree/orders/order-extras'
import { OrderHeader } from '../../../../../components/spree/orders/order-header'
import { OrderLogisticsCard } from '../../../../../components/spree/orders/order-logistics-card'
import { PaymentsCard } from '../../../../../components/spree/orders/order-payments-card'
import { OrderPostSale } from '../../../../../components/spree/orders/order-post-sale'
import {
  hasPurchaseOrder,
  OrderPurchaseOrderSection,
} from '../../../../../components/spree/orders/order-purchase-order-card'
import { SellerTransfersCard } from '../../../../../components/spree/orders/order-seller-transfers-card'
import { OrderSkeleton } from '../../../../../components/spree/orders/order-skeleton'
import { OrderDetailsCard } from '../../../../../components/spree/orders/order-summary-card'
import { OrderTimeline } from '../../../../../components/spree/orders/order-timeline'
import { useOrder } from '../../../../../hooks/use-order'
import { useSeller } from '../../../../../hooks/use-sellers'

export const Route = createFileRoute('/_authenticated/$storeId/orders/$orderId/')({
  // `payment` opens that payment's sheet, as a timeline entry links to it.
  validateSearch: (search: Record<string, unknown>): { payment?: string } => ({
    payment: typeof search.payment === 'string' ? search.payment : undefined,
  }),
  component: OrderDetailPage,
})

function OrderDetailPage() {
  const { t } = useTranslation()
  const { orderId } = Route.useParams()
  const { data: order, isLoading, error, refetch } = useOrder(orderId)
  const { permissions } = usePermissions()
  // The same request the order details make, so it is shared with them.
  const seller = useSeller(order?.seller_id ?? undefined)
  const entityIncomplete = useBusinessEntityIncomplete()
  const [editingPurchaseOrder, setEditingPurchaseOrder] = useState(false)

  if (isLoading) return <OrderSkeleton />
  if (error || !order) {
    return (
      <ErrorState
        title={t('admin.errors.failed_to_load_order')}
        description={t('admin.orders.detail.load_failed_message', { orderId })}
        error={error as Error | undefined}
        onRetry={() => refetch()}
      />
    )
  }

  // A seller who remits their own tax invoices the order themselves. When the
  // seller cannot be read, the server decides.
  const canGenerate =
    !order.seller_id || seller.isError || seller.data?.tax_remittance === 'platform'

  const showsPurchaseOrder = editingPurchaseOrder || hasPurchaseOrder(order)

  return (
    <ResourceLayout
      header={<OrderHeader order={order} />}
      main={
        <>
          {/* The order arrives without its fulfillments for a caller that may
              not read them; the card would show every item as unshipped. */}
          {order.fulfillments ? (
            <FulfillmentsCard order={order} />
          ) : (
            <OrderItemsCard order={order} />
          )}
          <OrderDigitalLinksCard order={order} />
          <OrderIssuedGiftCardsCard order={order} />
          <PaymentsCard order={order} />
          <TaxLinesCard order={order} />
          <OrderDiscountsCard order={order} />
          <FeesCard order={order} />
          {order.completed_at && (
            <OrderDocumentsCard
              orderId={order.id}
              currency={order.currency}
              canEdit={permissions.can('update', Subject.Order)}
              canGenerate={canGenerate}
              customerEmail={order.email}
              notice={canGenerate && entityIncomplete ? <BusinessEntityNotice /> : undefined}
            />
          )}
          {/* Nothing can come back from an order that has not been placed. */}
          {order.completed_at && <OrderPostSale order={order} />}
          <CommissionLinesCard order={order} />
          <SellerTransfersCard order={order} />
          <EditableApiCustomFieldsProvider
            ownerType="order"
            ownerId={order.id}
            resourceType="order"
            resourceLabel={t('admin.nav.orders').toLowerCase()}
          >
            <CustomFieldsInlineCard collapsible />
          </EditableApiCustomFieldsProvider>
          <RecordMetadataCard
            metadata={order.metadata}
            externalReferences={order.external_references}
          />
          <Slot name="order.form_main" context={{ order }} />
          {/* A draft is edited directly and has no history to show yet. */}
          {order.completed_at && <OrderTimeline order={order} />}
        </>
      }
      sidebar={
        <>
          <CustomerCard
            order={order}
            purchaseOrder={
              showsPurchaseOrder && (
                <OrderPurchaseOrderSection
                  order={order}
                  initialEditing={editingPurchaseOrder}
                  onOpen={() => setEditingPurchaseOrder(true)}
                  onClose={() => setEditingPurchaseOrder(false)}
                />
              )
            }
          />
          <OrderAgentCard order={order} />
          {/* A placed order takes no code or gift card, so only a used one is shown. */}
          {(!order.completed_at ||
            !!order.gift_card ||
            isPositiveMoney(order.gift_card_total) ||
            (!!order.coupon_code && isZeroMoney(order.discount_total))) && (
            <DiscountsCard order={order} />
          )}
          <OrderLogisticsCard order={order} />
          <OrderExtras
            order={order}
            onAddPurchaseOrder={
              showsPurchaseOrder ? undefined : () => setEditingPurchaseOrder(true)
            }
          />
          <OrderDetailsCard order={order} />
          {/* A draft is where a negotiated price starts. */}
          {!order.completed_at && <EnterprisePreviewNote previewKey="orders.quotes" />}
          <Slot name="order.form_sidebar" context={{ order }} />
        </>
      }
    />
  )
}
