import { DISCOUNT_KINDS, ID_PREFIXES } from '@spree/core'
import { index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

/** What a promotion or staff took off a line, a fulfillment or a whole purchase. */
export const discounts = snakeCase.table(
  'spree_discounts',
  {
    id: prefixedId(ID_PREFIXES.discount).primaryKey(),
    label: varchar().notNull(),
    code: varchar(),
    kind: varchar({ enum: DISCOUNT_KINDS }).notNull(),
    cartId: prefixedId(ID_PREFIXES.cart),
    orderId: prefixedId(ID_PREFIXES.order),
    promotionActionId: prefixedId(ID_PREFIXES.promotion_action),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    amount: money().notNull(),
    /** The rate or amount the discount was worked out from. */
    value: money(),
    valueType: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.code),
    index().on(t.fulfillmentId),
    index().on(t.lineItemId),
    index().on(t.lineItemId, t.kind),
    index().on(t.orderId),
    index().on(t.promotionActionId),
    index().on(t.promotionId),
  ],
)

export type Discount = typeof discounts.$inferSelect
export type DiscountId = Discount['id']
