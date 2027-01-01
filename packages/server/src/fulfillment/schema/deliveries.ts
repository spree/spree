import { DELIVERY_STATUSES, ID_PREFIXES } from '@spree/core'
import { index, jsonb, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

/** The tracking of one parcel. */
export const deliveries = snakeCase.table(
  'spree_deliveries',
  {
    id: prefixedId(ID_PREFIXES.delivery).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    status: varchar({ enum: DELIVERY_STATUSES }).notNull().default('pending'),
    shippingLabelId: prefixedId(ID_PREFIXES.shipping_label),
    ownerType: typeName<'fulfillment' | 'return'>().notNull(),
    ownerId: polymorphicId(['fulfillment', 'return']).notNull(),
    trackingNumber: varchar().notNull(),
    trackingUrl: varchar(),
    carrier: varchar(),
    service: varchar(),
    /** What the carrier sent about the parcel. */
    details: jsonb().$type<Record<string, unknown>>(),
    estimatedDeliveryAt: timestamp(),
    deliveredAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.ownerType, t.ownerId),
    uniqueIndex().on(t.ownerType, t.ownerId, t.trackingNumber),
    uniqueIndex().on(t.shippingLabelId),
    index().on(t.storeId),
    index().on(t.storeId, t.trackingNumber),
  ],
)

export type Delivery = typeof deliveries.$inferSelect
export type DeliveryId = Delivery['id']
