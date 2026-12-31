import { RecordMetadataCard, Slot } from '@spree/dashboard-core'
import { ErrorState, ResourceLayout } from '@spree/dashboard-ui'
import { createFileRoute } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import {
  CartHeader,
  CartItemsSection,
  CartMarketingSection,
  CartSummaryCard,
} from '../../../../../components/spree/carts/cart-cards'
import {
  DiscountsSection,
  FeesSection,
  TaxLinesSection,
} from '../../../../../components/spree/orders/order-adjustments-cards'
import { PurchaseCustomerCard } from '../../../../../components/spree/orders/order-customer-card'
import { DiscountsCard } from '../../../../../components/spree/orders/order-discounts-sidebar-card'
import { OrderLogisticsCard } from '../../../../../components/spree/orders/order-logistics-card'
import { SpecialInstructionsCard } from '../../../../../components/spree/orders/order-notes-cards'
import { OrderSkeleton } from '../../../../../components/spree/orders/order-skeleton'
import { useCart } from '../../../../../hooks/use-carts'

export const Route = createFileRoute('/_authenticated/$storeId/orders/carts/$cartId')({
  component: CartDetailPage,
})

/**
 * One cart a shopper has not checked out, laid out as a draft order's page
 * and with its cards, but read-only: nothing here writes. A cart that became
 * an order is read on the order.
 */
function CartDetailPage() {
  const { t } = useTranslation()
  const { cartId } = Route.useParams()
  const { data: cart, isLoading, error, refetch } = useCart(cartId)

  if (isLoading) return <OrderSkeleton />
  if (error || !cart) {
    const notFound = (error as { status?: number } | null)?.status === 404
    return (
      <ErrorState
        title={
          notFound ? t('admin.carts.detail.not_found_title') : t('admin.carts.detail.load_failed')
        }
        description={notFound ? t('admin.carts.detail.not_found_description') : undefined}
        error={error as Error | undefined}
        onRetry={notFound ? undefined : () => refetch()}
      />
    )
  }

  return (
    <ResourceLayout
      header={<CartHeader cart={cart} />}
      main={
        <>
          <CartItemsSection cart={cart} />
          <TaxLinesSection
            taxLines={cart.tax_lines}
            currency={cart.currency}
            emptyMessage={t('admin.carts.detail.taxes_empty')}
          />
          <DiscountsSection
            discounts={cart.discounts}
            currency={cart.currency}
            emptyMessage={t('admin.carts.detail.discounts_empty')}
          />
          <FeesSection
            fees={cart.fees}
            currency={cart.currency}
            emptyMessage={t('admin.carts.detail.fees_empty')}
          />
          {/* The totals follow the adjustments they add up. */}
          <CartSummaryCard cart={cart} />
          <RecordMetadataCard metadata={cart.metadata} />
          <Slot name="cart.main" context={{ cart }} />
        </>
      }
      sidebar={
        <>
          <PurchaseCustomerCard
            customer={cart.customer}
            email={cart.contact_email}
            company={
              cart.company_id ? { id: cart.company_id, name: cart.company_name ?? '' } : undefined
            }
            shippingAddress={cart.shipping_address}
            billingAddress={cart.billing_address}
            billingSameAsShipping={cart.shipping_eq_billing_address}
          >
            <CartMarketingSection cart={cart} />
          </PurchaseCustomerCard>
          <DiscountsCard order={cart} readOnly />
          <OrderLogisticsCard order={cart} />
          <SpecialInstructionsCard order={cart} readOnly />
          <Slot name="cart.sidebar" context={{ cart }} />
        </>
      }
    />
  )
}
