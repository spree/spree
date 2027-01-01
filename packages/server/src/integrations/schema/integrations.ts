import { ID_PREFIXES } from '@spree/core'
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
import { prefixedId, timestamps, typeName } from '../../db/columns'

export const integrations = snakeCase.table(
  'spree_integrations',
  {
    id: prefixedId(ID_PREFIXES.integration).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    type: typeName([], { family: 'Integration', fullPath: true }).notNull(),
    active: boolean().notNull().default(false),
    ...timestamps,
  },
  (t) => [
    index().on(t.active),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.type),
    index().on(t.type),
  ],
)

export type Integration = typeof integrations.$inferSelect
export type IntegrationId = Integration['id']

export const integrationLogs = snakeCase.table(
  'spree_integration_logs',
  {
    id: prefixedId(ID_PREFIXES.integration_log).primaryKey(),
    /** The HTTP status of the answer; null when there was none. */
    status: integer(),
    integrationId: prefixedId(ID_PREFIXES.integration).notNull(),
    operation: varchar().notNull(),
    error: varchar(),
    durationMs: integer().notNull().default(0),
    request: jsonb().$type<unknown>(),
    response: jsonb().$type<unknown>(),
    createdAt: timestamp().notNull(),
  },
  (t) => [index().on(t.createdAt), index().on(t.integrationId, t.createdAt)],
)

export type IntegrationLog = typeof integrationLogs.$inferSelect
export type IntegrationLogId = IntegrationLog['id']
