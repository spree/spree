import { ID_PREFIXES } from '@spree/core'
import { boolean, date, index, snakeCase, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

/** A delivery method offered for a fulfillment, with its price. */
export const deliveryRates = snakeCase.table(
  'spree_delivery_rates',
  {
    id: prefixedId(ID_PREFIXES.delivery_rate).primaryKey(),
    name: varchar(),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    deliveryMethodId: prefixedId(ID_PREFIXES.delivery_method),
    taxRateId: prefixedId(ID_PREFIXES.tax_rate),
    selected: boolean().default(false),
    cost: money().default('0'),
    carrier: varchar(),
    serviceLevel: varchar(),
    estimatedDeliveryDate: date(),
    unpriced: boolean().notNull().default(false),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveryMethodId),
    index().on(t.fulfillmentId),
    index().on(t.fulfillmentId, t.deliveryMethodId),
    index().on(t.selected),
    index().on(t.taxRateId),
  ],
)

export type DeliveryRate = typeof deliveryRates.$inferSelect
export type DeliveryRateId = DeliveryRate['id']
