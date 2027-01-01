import {
  FULFILLMENT_ITEM_STATUSES,
  FULFILLMENT_STATUSES,
  type FulfillmentItemStatus,
  type FulfillmentStatus,
  type FulfillmentType,
  ID_PREFIXES,
} from '@spree/core'
import {
  boolean,
  index,
  integer,
  jsonb,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

export const fulfillments = snakeCase.table(
  'spree_fulfillments',
  {
    id: prefixedId(ID_PREFIXES.fulfillment).primaryKey(),
    number: varchar(),
    status: varchar({ enum: FULFILLMENT_STATUSES })
      .$type<FulfillmentStatus>()
      .default('unfulfilled'),
    orderId: prefixedId(ID_PREFIXES.order),
    addressId: prefixedId(ID_PREFIXES.address),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location),
    cartId: prefixedId(ID_PREFIXES.cart),
    tracking: varchar(),
    cost: money().default('0'),
    adjustmentTotal: money().default('0'),
    additionalTaxTotal: money().default('0'),
    discountTotal: money().default('0'),
    includedTaxTotal: money().notNull().default('0'),
    preTaxAmount: money().notNull().default('0'),
    /**
     * Set by the upgrade to Spree 6 only; the provider of the selected delivery method
     * says how a newer one reaches the buyer.
     */
    fulfillmentType: varchar().$type<FulfillmentType>(),
    /** The pickup point the buyer chose. */
    pickupPointData: jsonb().$type<Record<string, unknown>>(),
    fulfilledAt: timestamp(),
    deliveredAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.addressId),
    index().on(t.cartId),
    uniqueIndex().on(t.number),
    index().on(t.orderId),
    index().on(t.status),
    index().on(t.stockLocationId),
    index().on(t.tracking),
  ],
)

export type Fulfillment = typeof fulfillments.$inferSelect
export type FulfillmentId = Fulfillment['id']

/** Units of an order line in a fulfillment. */
export const fulfillmentItems = snakeCase.table(
  'spree_fulfillment_items',
  {
    id: prefixedId(ID_PREFIXES.fulfillment_item).primaryKey(),
    status: varchar({ enum: FULFILLMENT_ITEM_STATUSES }).$type<FulfillmentItemStatus>(),
    variantId: prefixedId(ID_PREFIXES.variant),
    orderId: prefixedId(ID_PREFIXES.order),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    pending: boolean().default(true),
    quantity: integer().default(1),
    /** Sent by an exchange or a claim. */
    replacement: boolean().notNull().default(false),
    ...timestamps,
  },
  (t) => [
    index().on(t.fulfillmentId),
    index().on(t.lineItemId),
    index().on(t.orderId),
    index().on(t.variantId),
  ],
)

export type FulfillmentItem = typeof fulfillmentItems.$inferSelect
export type FulfillmentItemId = FulfillmentItem['id']
