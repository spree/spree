import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const inventoryRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    purchaseOrderItems: {
      purchaseOrder: r.one.purchaseOrders({
        from: r.purchaseOrderItems.purchaseOrderId,
        to: r.purchaseOrders.id,
      }),
      variant: r.one.variants({ from: r.purchaseOrderItems.variantId, to: r.variants.id }),
      stockReceiptItems: r.many.stockReceiptItems({
        from: r.purchaseOrderItems.id,
        to: r.stockReceiptItems.lineId,
        where: { lineType: 'purchase_order_item' },
      }),
    },
    purchaseOrders: {
      createdBy: r.one.adminUsers({ from: r.purchaseOrders.createdById, to: r.adminUsers.id }),
      destinationLocation: r.one.stockLocations({
        from: r.purchaseOrders.destinationLocationId,
        to: r.stockLocations.id,
      }),
      store: r.one.stores({ from: r.purchaseOrders.storeId, to: r.stores.id, where: notDeleted }),
      supplier: r.one.suppliers({
        from: r.purchaseOrders.supplierId,
        to: r.suppliers.id,
        where: notDeleted,
      }),
      items: r.many.purchaseOrderItems({
        from: r.purchaseOrders.id,
        to: r.purchaseOrderItems.purchaseOrderId,
      }),
      stockMovements: r.many.stockMovements({
        from: r.purchaseOrders.id,
        to: r.stockMovements.purchaseOrderId,
      }),
      stockReceipts: r.many.stockReceipts({
        from: r.purchaseOrders.id,
        to: r.stockReceipts.receivableId,
        where: { receivableType: 'purchase_order' },
      }),
      customFields: r.many.customFields({
        from: r.purchaseOrders.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'purchase_order' },
      }),
    },
    stockLevels: {
      stockLocation: r.one.stockLocations({
        from: r.stockLevels.stockLocationId,
        to: r.stockLocations.id,
      }),
      variant: r.one.variants({ from: r.stockLevels.variantId, to: r.variants.id }),
      stockMovements: r.many.stockMovements({
        from: r.stockLevels.id,
        to: r.stockMovements.stockLevelId,
      }),
      stockReservations: r.many.stockReservations({
        from: r.stockLevels.id,
        to: r.stockReservations.stockLevelId,
      }),
      customFields: r.many.customFields({
        from: r.stockLevels.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'stock_level' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.stockLevels.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'stock_level' },
      }),
    },
    stockLocations: {
      seller: r.one.sellers({
        from: r.stockLocations.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.stockLocations.storeId, to: r.stores.id, where: notDeleted }),
      fulfillments: r.many.fulfillments({
        from: r.stockLocations.id,
        to: r.fulfillments.stockLocationId,
      }),
      stockLevels: r.many.stockLevels({
        from: r.stockLocations.id,
        to: r.stockLevels.stockLocationId,
        where: notDeleted,
      }),
      stockLevelsWithDeleted: r.many.stockLevels({
        from: r.stockLocations.id,
        to: r.stockLevels.stockLocationId,
      }),
      externalReferences: r.many.externalReferences({
        from: r.stockLocations.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'stock_location' },
      }),
    },
    stockMovements: {
      exchange: r.one.exchanges({ from: r.stockMovements.exchangeId, to: r.exchanges.id }),
      fulfillment: r.one.fulfillments({
        from: r.stockMovements.fulfillmentId,
        to: r.fulfillments.id,
      }),
      order: r.one.orders({ from: r.stockMovements.orderId, to: r.orders.id }),
      purchaseOrder: r.one.purchaseOrders({
        from: r.stockMovements.purchaseOrderId,
        to: r.purchaseOrders.id,
      }),
      return: r.one.returns({ from: r.stockMovements.returnId, to: r.returns.id }),
      stockLevel: r.one.stockLevels({ from: r.stockMovements.stockLevelId, to: r.stockLevels.id }),
      stockReceipt: r.one.stockReceipts({
        from: r.stockMovements.stockReceiptId,
        to: r.stockReceipts.id,
      }),
      stockTransfer: r.one.stockTransfers({
        from: r.stockMovements.stockTransferId,
        to: r.stockTransfers.id,
        where: notDeleted,
      }),
    },
    stockReceiptItems: {
      linePurchaseOrderItem: whenType(
        r.one.purchaseOrderItems({ from: r.stockReceiptItems.lineId, to: r.purchaseOrderItems.id }),
        { lineType: 'purchase_order_item' },
      ),
      lineStockTransferItem: whenType(
        r.one.stockTransferItems({ from: r.stockReceiptItems.lineId, to: r.stockTransferItems.id }),
        { lineType: 'stock_transfer_item' },
      ),
      stockReceipt: r.one.stockReceipts({
        from: r.stockReceiptItems.stockReceiptId,
        to: r.stockReceipts.id,
      }),
    },
    stockReceipts: {
      receivablePurchaseOrder: whenType(
        r.one.purchaseOrders({ from: r.stockReceipts.receivableId, to: r.purchaseOrders.id }),
        { receivableType: 'purchase_order' },
      ),
      receivableStockTransfer: whenType(
        r.one.stockTransfers({ from: r.stockReceipts.receivableId, to: r.stockTransfers.id }),
        { receivableType: 'stock_transfer' },
      ),
      receivedByAdminUser: whenType(
        r.one.adminUsers({ from: r.stockReceipts.receivedById, to: r.adminUsers.id }),
        { receivedByType: 'admin_user' },
      ),
      receivedByApiKey: whenType(
        r.one.apiKeys({ from: r.stockReceipts.receivedById, to: r.apiKeys.id }),
        { receivedByType: 'api_key' },
      ),
      store: r.one.stores({ from: r.stockReceipts.storeId, to: r.stores.id, where: notDeleted }),
      items: r.many.stockReceiptItems({
        from: r.stockReceipts.id,
        to: r.stockReceiptItems.stockReceiptId,
      }),
      stockMovements: r.many.stockMovements({
        from: r.stockReceipts.id,
        to: r.stockMovements.stockReceiptId,
      }),
    },
    stockReservations: {
      cart: r.one.carts({ from: r.stockReservations.cartId, to: r.carts.id }),
      lineItem: r.one.lineItems({ from: r.stockReservations.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.stockReservations.orderId, to: r.orders.id }),
      stockLevel: r.one.stockLevels({
        from: r.stockReservations.stockLevelId,
        to: r.stockLevels.id,
        where: notDeleted,
      }),
    },
    stockTransferItems: {
      stockTransfer: r.one.stockTransfers({
        from: r.stockTransferItems.stockTransferId,
        to: r.stockTransfers.id,
        where: notDeleted,
      }),
      variant: r.one.variants({ from: r.stockTransferItems.variantId, to: r.variants.id }),
      stockReceiptItems: r.many.stockReceiptItems({
        from: r.stockTransferItems.id,
        to: r.stockReceiptItems.lineId,
        where: { lineType: 'stock_transfer_item' },
      }),
    },
    stockTransfers: {
      createdBy: r.one.adminUsers({ from: r.stockTransfers.createdById, to: r.adminUsers.id }),
      destinationLocation: r.one.stockLocations({
        from: r.stockTransfers.destinationLocationId,
        to: r.stockLocations.id,
      }),
      sourceLocation: r.one.stockLocations({
        from: r.stockTransfers.sourceLocationId,
        to: r.stockLocations.id,
      }),
      store: r.one.stores({ from: r.stockTransfers.storeId, to: r.stores.id, where: notDeleted }),
      items: r.many.stockTransferItems({
        from: r.stockTransfers.id,
        to: r.stockTransferItems.stockTransferId,
      }),
      stockMovements: r.many.stockMovements({
        from: r.stockTransfers.id,
        to: r.stockMovements.stockTransferId,
      }),
      stockReceipts: r.many.stockReceipts({
        from: r.stockTransfers.id,
        to: r.stockReceipts.receivableId,
        where: { receivableType: 'stock_transfer' },
      }),
      customFields: r.many.customFields({
        from: r.stockTransfers.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'stock_transfer' },
      }),
    },
    suppliers: {
      store: r.one.stores({ from: r.suppliers.storeId, to: r.stores.id, where: notDeleted }),
      purchaseOrders: r.many.purchaseOrders({
        from: r.suppliers.id,
        to: r.purchaseOrders.supplierId,
      }),
      customFields: r.many.customFields({
        from: r.suppliers.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'supplier' },
      }),
    },
  }))
