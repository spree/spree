import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import {
  EMPTY_PURCHASE_ORDER,
  PurchaseOrderForm,
  type PurchaseOrderFormValues,
  type PurchaseOrderSubmitValues,
} from '../../../../components/spree/purchase-order-form'
import { useCreatePurchaseOrder } from '../../../../hooks/use-purchase-orders'
import { prefilledLines, prefilledVariantSchema } from '../../../../lib/prefilled-variant'

export const Route = createFileRoute('/_authenticated/$storeId/purchase-orders/new')({
  // `supplier_id` arrives from a supplier's page, which raises orders to it.
  validateSearch: prefilledVariantSchema.extend({ supplier_id: z.string().optional() }),
  component: NewPurchaseOrderPage,
})

function NewPurchaseOrderPage() {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const search = Route.useSearch()
  const navigate = useNavigate()
  const createMutation = useCreatePurchaseOrder()

  // Arriving from an Inventory row: that SKU is on the order, delivered to
  // the warehouse the merchant was looking at.
  const initial: PurchaseOrderFormValues = {
    ...EMPTY_PURCHASE_ORDER,
    destinationId: search.stock_location_id ?? '',
    supplierId: search.supplier_id ?? '',
    lines: prefilledLines(search, true),
  }

  async function handleSubmit(values: PurchaseOrderSubmitValues) {
    // The hook toasts the refusal; navigating would hide it.
    const purchaseOrder = await createMutation
      .mutateAsync({
        supplier_id: values.supplierId,
        destination_location_id: values.destinationId,
        currency: values.currency,
        expected_at: values.expectedAt,
        cancel_by: values.cancelBy,
        reference: values.reference.trim() || undefined,
        notes: values.notes.trim() || undefined,
        items: values.lines.map((line) => ({
          variant_id: line.variant.id,
          quantity_ordered: line.quantity,
          unit_cost: line.unitCost,
        })),
      })
      .catch(() => undefined)
    if (!purchaseOrder) return

    navigate({
      to: '/$storeId/purchase-orders/$purchaseOrderId',
      params: { storeId, purchaseOrderId: purchaseOrder.id },
      replace: true,
    })
  }

  return (
    <PurchaseOrderForm
      initial={initial}
      title={t('admin.purchase_orders.new_title')}
      backTo="purchase-orders"
      submitLabel={t('admin.purchase_orders.actions.create_draft')}
      pendingLabel={t('admin.actions.creating')}
      pending={createMutation.isPending}
      onSubmit={handleSubmit}
      onCancel={() => navigate({ to: '/$storeId/purchase-orders', params: { storeId } })}
    />
  )
}
