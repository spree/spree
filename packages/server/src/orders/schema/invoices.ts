import {
  ID_PREFIXES,
  INVOICE_KINDS,
  INVOICE_REQUEST_STATUSES,
  INVOICE_SOURCES,
  type InvoiceRequestStatus,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import { date, index, jsonb, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  metadata,
  money,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const invoices = snakeCase.table(
  'spree_invoices',
  {
    id: prefixedId(ID_PREFIXES.invoice).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    kind: varchar({ enum: INVOICE_KINDS }).notNull(),
    orderId: prefixedId(ID_PREFIXES.order),
    sellerPayoutId: prefixedId(ID_PREFIXES.seller_payout),
    originalInvoiceId: prefixedId(ID_PREFIXES.invoice),
    issuerType: typeName<'business_entity' | 'seller'>().notNull(),
    issuerId: polymorphicId(['business_entity', 'seller']).notNull(),
    uploadedByType: typeName<Actor>(),
    uploadedById: polymorphicId(ACTOR_TYPES),
    source: varchar({ enum: INVOICE_SOURCES }).notNull(),
    issuedOn: date().notNull(),
    suppliedOn: date(),
    currency: varchar().notNull(),
    netTotal: money(),
    taxTotal: money(),
    total: money().notNull(),
    taxSummary: jsonb().$type<Record<string, unknown>[]>(),
    issuerTaxIdentifiers: jsonb().$type<{ kind: string; value: string }[]>(),
    sentAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    uniqueIndex().on(t.issuerType, t.issuerId, t.kind, t.number),
    index().on(t.orderId, t.kind),
    index().on(t.originalInvoiceId),
    index().on(t.sellerPayoutId),
    index().on(t.storeId, t.issuedOn),
  ],
)

export type Invoice = typeof invoices.$inferSelect
export type InvoiceId = Invoice['id']

/** A buyer who asked for an invoice after checkout. */
export const invoiceRequests = snakeCase.table(
  'spree_invoice_requests',
  {
    id: prefixedId(ID_PREFIXES.invoice_request).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    status: varchar({ enum: INVOICE_REQUEST_STATUSES })
      .$type<InvoiceRequestStatus>()
      .notNull()
      .default('open'),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    billingAddressId: prefixedId(ID_PREFIXES.address),
    invoiceId: prefixedId(ID_PREFIXES.invoice),
    companyName: varchar(),
    taxId: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.billingAddressId),
    index().on(t.customerId),
    index().on(t.invoiceId),
    uniqueIndex().on(t.orderId).where(sql`${t.status} = 'open'`),
    index().on(t.orderId),
    index().on(t.storeId),
  ],
)

export type InvoiceRequest = typeof invoiceRequests.$inferSelect
export type InvoiceRequestId = InvoiceRequest['id']
