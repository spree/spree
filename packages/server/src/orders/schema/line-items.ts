import { ID_PREFIXES } from '@spree/core'
import { index, integer, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

/** A line of a cart or of an order: exactly one of `cartId` and `orderId` is set. */
export const lineItems = snakeCase.table(
  'spree_line_items',
  {
    id: prefixedId(ID_PREFIXES.line_item).primaryKey(),
    cartId: prefixedId(ID_PREFIXES.cart),
    orderId: prefixedId(ID_PREFIXES.order),
    variantId: prefixedId(ID_PREFIXES.variant),
    sellerId: prefixedId(ID_PREFIXES.seller),
    quantity: integer().notNull(),
    currency: varchar(),
    price: money().notNull(),
    /** The provider that set the price; `manual` for one set by staff. */
    priceSource: varchar(),
    priceListId: prefixedId(ID_PREFIXES.price_list),
    costPrice: money(),
    taxCategoryId: prefixedId(ID_PREFIXES.tax_category),
    discountTotal: money().default('0'),
    adjustmentTotal: money().default('0'),
    preTaxAmount: money().notNull().default('0'),
    includedTaxTotal: money().notNull().default('0'),
    additionalTaxTotal: money().default('0'),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.orderId),
    index().on(t.priceListId),
    index().on(t.sellerId),
    index().on(t.taxCategoryId),
    index().on(t.variantId),
  ],
)

export type LineItem = typeof lineItems.$inferSelect
export type LineItemId = LineItem['id']
