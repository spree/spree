import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const importsExportsRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    exports: {
      seller: r.one.sellers({ from: r.exports.sellerId, to: r.sellers.id }),
      store: r.one.stores({ from: r.exports.storeId, to: r.stores.id, where: notDeleted }),
      user: r.one.adminUsers({ from: r.exports.userId, to: r.adminUsers.id }),
      files: r.many.files({
        from: r.exports.id,
        to: r.files.resourceId,
        where: { resourceType: 'export' },
      }),
    },
    importMappings: {
      import: r.one.imports({ from: r.importMappings.importId, to: r.imports.id }),
    },
    importRows: {
      import: r.one.imports({ from: r.importRows.importId, to: r.imports.id }),
      itemCustomer: whenType(r.one.customers({ from: r.importRows.itemId, to: r.customers.id }), {
        itemType: 'customer',
      }),
      itemProduct: whenType(r.one.products({ from: r.importRows.itemId, to: r.products.id }), {
        itemType: 'product',
      }),
      itemPurchaseOrder: whenType(
        r.one.purchaseOrders({ from: r.importRows.itemId, to: r.purchaseOrders.id }),
        { itemType: 'purchase_order' },
      ),
      itemVariant: whenType(r.one.variants({ from: r.importRows.itemId, to: r.variants.id }), {
        itemType: 'variant',
      }),
    },
    imports: {
      seller: r.one.sellers({ from: r.imports.sellerId, to: r.sellers.id }),
      store: r.one.stores({ from: r.imports.storeId, to: r.stores.id, where: notDeleted }),
      user: r.one.adminUsers({ from: r.imports.userId, to: r.adminUsers.id }),
      mappings: r.many.importMappings({ from: r.imports.id, to: r.importMappings.importId }),
      rows: r.many.importRows({ from: r.imports.id, to: r.importRows.importId }),
      files: r.many.files({
        from: r.imports.id,
        to: r.files.resourceId,
        where: { resourceType: 'import' },
      }),
    },
  }))
