import type { TaxabilityReason } from '@spree/core'
import { ID_PREFIXES } from '@spree/core'
import { boolean, index, jsonb, numeric, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

/** The tax charged on one thing: a line, a fulfillment or a fee, or taken back on a return. */
export const taxLines = snakeCase.table(
  'spree_tax_lines',
  {
    id: prefixedId(ID_PREFIXES.tax_line).primaryKey(),
    label: varchar().notNull(),
    cartId: prefixedId(ID_PREFIXES.cart),
    orderId: prefixedId(ID_PREFIXES.order),
    taxRateId: prefixedId(ID_PREFIXES.tax_rate),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    feeId: prefixedId(ID_PREFIXES.fee),
    returnLineItemId: prefixedId(ID_PREFIXES.return_line_item),
    claimLineItemId: prefixedId(ID_PREFIXES.claim_line_item),
    exchangeLineItemId: prefixedId(ID_PREFIXES.exchange_line_item),
    originalTaxLineId: prefixedId(ID_PREFIXES.tax_line),
    amount: money().notNull(),
    rate: numeric({ precision: 8, scale: 5 }).notNull(),
    /** Already part of the price. */
    included: boolean().notNull(),
    providerId: varchar(),
    /** What the tax provider returned. */
    data: jsonb().$type<Record<string, unknown>>(),
    taxabilityReason: varchar().$type<TaxabilityReason>(),
    countryCode: varchar(),
    stateCode: varchar(),
    /** Given back rather than charged. */
    credit: boolean().notNull().default(false),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.claimLineItemId),
    index().on(t.countryCode, t.stateCode),
    index().on(t.exchangeLineItemId),
    index().on(t.feeId),
    index().on(t.fulfillmentId),
    index().on(t.lineItemId),
    index().on(t.orderId),
    index().on(t.originalTaxLineId),
    index().on(t.returnLineItemId),
    index().on(t.taxRateId),
    index().on(t.taxabilityReason),
  ],
)

export type TaxLine = typeof taxLines.$inferSelect
export type TaxLineId = TaxLine['id']
