import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import {
  boolean,
  index,
  integer,
  jsonb,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps } from '../../db/columns'

export const webhookEndpoints = snakeCase.table(
  'spree_webhook_endpoints',
  {
    id: prefixedId(ID_PREFIXES.webhook_endpoint).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar(),
    url: varchar().notNull(),
    active: boolean().notNull().default(true),
    /** Event names, or patterns such as `order.*`. */
    subscriptions: jsonb().$type<string[]>().notNull(),
    disabledReason: varchar(),
    disabledAt: timestamp(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [index().on(t.active), index().on(t.deletedAt), index().on(t.storeId)],
)

export type WebhookEndpoint = typeof webhookEndpoints.$inferSelect
export type WebhookEndpointId = WebhookEndpoint['id']

export const webhookDeliveries = snakeCase.table(
  'spree_webhook_deliveries',
  {
    id: prefixedId(ID_PREFIXES.webhook_delivery).primaryKey(),
    webhookEndpointId: prefixedId(ID_PREFIXES.webhook_endpoint).notNull(),
    eventName: varchar().notNull(),
    responseCode: integer(),
    errorType: varchar(),
    executionTime: integer(),
    requestErrors: text(),
    success: boolean(),
    eventId: varchar(),
    deliveredAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveredAt),
    index().on(t.eventName),
    index().on(t.responseCode),
    index().on(t.success),
    index().on(t.webhookEndpointId),
    uniqueIndex().on(t.webhookEndpointId, t.eventId).where(sql`${t.eventId} is not null`),
  ],
)

export type WebhookDelivery = typeof webhookDeliveries.$inferSelect
export type WebhookDeliveryId = WebhookDelivery['id']
