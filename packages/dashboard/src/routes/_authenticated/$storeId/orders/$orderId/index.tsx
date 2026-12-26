import {
  OrderDocumentsCard,
  RecordMetadataCard,
  Slot,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import { ErrorState, ResourceLayout } from '@spree/dashboard-ui'
import { createFileRoute } from '@tanstack/react-router'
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
  OrderClaimsCard,
  OrderExchangesCard,
} from '../../../../../components/spree/order-post-sale-cards'
import { OrderReturnsCard } from '../../../../../components/spree/order-returns-card'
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
import { OrderHeader } from '../../../../../components/spree/orders/order-header'
import { OrderLogisticsCard } from '../../../../../components/spree/orders/order-logistics-card'
import { MarketplaceCard } from '../../../../../components/spree/orders/order-marketplace-card'
import {
  InternalNoteCard,
  SpecialInstructionsCard,
  TagsCard,
} from '../../../../../components/spree/orders/order-notes-cards'
import { PaymentsCard } from '../../../../../components/spree/orders/order-payments-card'
import { OrderPurchaseOrderCard } from '../../../../../components/spree/orders/order-purchase-order-card'
import { SellerTransfersCard } from '../../../../../components/spree/orders/order-seller-transfers-card'
import { OrderSkeleton } from '../../../../../components/spree/orders/order-skeleton'
import { OrderSummaryCard } from '../../../../../components/spree/orders/order-summary-card'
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
  const { permissions, permissionKeys } = usePermissions()
  // The same request the marketplace card makes, so it is shared with it.
  const seller = useSeller(order?.seller_id ?? undefined)
  const entityIncomplete = useBusinessEntityIncomplete()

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

  return (
    <ResourceLayout
      header={<OrderHeader order={order} />}
      main={
        <>
          {/* The order arrives without its fulfillments for a role that may
              not read them; the card would show every item as unshipped. */}
          {permissionKeys.includes('read_fulfillments') ? (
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
          {/* The totals follow the payments and adjustments they add up. */}
          <OrderSummaryCard order={order} />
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
          {/* Nothing can come back from an order that has not been placed:
              all three read fulfilled units, and a draft has none, so they
              would only ever render an empty card with a disabled action. */}
          {order.completed_at && (
            <>
              <OrderReturnsCard order={order} />
              <OrderExchangesCard order={order} />
              <OrderClaimsCard order={order} />
            </>
          )}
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
          <CustomerCard order={order} />
          <OrderAgentCard order={order} />
          <MarketplaceCard order={order} />
          <TagsCard order={order} />
          <DiscountsCard order={order} />
          <OrderLogisticsCard order={order} />
          <OrderPurchaseOrderCard order={order} />
          <SpecialInstructionsCard order={order} />
          <InternalNoteCard order={order} />
          {/* A draft is where a negotiated price starts. */}
          {!order.completed_at && <EnterprisePreviewNote previewKey="orders.quotes" />}
          <Slot name="order.form_sidebar" context={{ order }} />
        </>
      }
    />
  )
}
