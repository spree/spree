import {
  ID_PREFIXES,
  SHIPPING_LABEL_FORMATS,
  SHIPPING_LABEL_SOURCES,
  SHIPPING_LABEL_STATUSES,
  type ShippingLabelStatus,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

export const shippingLabels = snakeCase.table(
  'spree_shipping_labels',
  {
    id: prefixedId(ID_PREFIXES.shipping_label).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    status: varchar({ enum: SHIPPING_LABEL_STATUSES }).$type<ShippingLabelStatus>().notNull(),
    integrationId: prefixedId(ID_PREFIXES.integration),
    ownerType: typeName<'fulfillment' | 'return'>().notNull(),
    ownerId: polymorphicId(['fulfillment', 'return']).notNull(),
    source: varchar({ enum: SHIPPING_LABEL_SOURCES }).notNull(),
    externalId: varchar(),
    carrier: varchar(),
    service: varchar(),
    trackingNumber: varchar(),
    cost: money().notNull().default('0'),
    currency: varchar(),
    format: varchar({ enum: SHIPPING_LABEL_FORMATS }),
    refundedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.integrationId),
    uniqueIndex().on(t.ownerType, t.ownerId).where(sql`${t.status} <> 'refunded'`),
    index().on(t.ownerType, t.ownerId),
    index().on(t.ownerType, t.ownerId),
    index().on(t.storeId),
  ],
)

export type ShippingLabel = typeof shippingLabels.$inferSelect
export type ShippingLabelId = ShippingLabel['id']
