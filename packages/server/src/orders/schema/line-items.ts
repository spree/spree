import { index, integer, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

/** A line of a cart or of an order: exactly one of `cartId` and `orderId` is set. */
export const lineItems = snakeCase.table(
  'spree_line_items',
  {
    id: prefixedId('li').primaryKey(),
    cartId: prefixedId('cart'),
    orderId: prefixedId('or'),
    variantId: prefixedId('variant'),
    sellerId: prefixedId('sel'),
    quantity: integer().notNull(),
    currency: varchar(),
    price: money().notNull(),
    /** The provider that set the price; `manual` for one set by staff. */
    priceSource: varchar(),
    priceListId: prefixedId('pl'),
    costPrice: money(),
    taxCategoryId: prefixedId('taxcat'),
    discountTotal: money(),
    adjustmentTotal: money(),
    preTaxAmount: money().notNull(),
    includedTaxTotal: money().notNull(),
    additionalTaxTotal: money(),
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
