import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

export const allowedOrigins = snakeCase.table(
  'spree_allowed_origins',
  {
    id: prefixedId(ID_PREFIXES.allowed_origin).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    origin: varchar().notNull(),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.origin)],
)

export type AllowedOrigin = typeof allowedOrigins.$inferSelect
export type AllowedOriginId = AllowedOrigin['id']
