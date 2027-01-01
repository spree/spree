import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

export const orderDocuments = snakeCase.table(
  'spree_order_documents',
  {
    id: prefixedId(ID_PREFIXES.order_document).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    label: varchar().notNull(),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    uploadedByType: typeName<'admin_user' | 'api_key' | 'customer'>(),
    uploadedById: polymorphicId(['admin_user', 'api_key', 'customer']),
    customerVisible: boolean().notNull().default(false),
    uploadedByCustomer: boolean().notNull().default(false),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.orderId), index().on(t.storeId)],
)

export type OrderDocument = typeof orderDocuments.$inferSelect
export type OrderDocumentId = OrderDocument['id']
