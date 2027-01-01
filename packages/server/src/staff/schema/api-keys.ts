import { API_KEY_TYPES, ID_PREFIXES } from '@spree/core'
import { boolean, index, jsonb, snakeCase, timestamp, varchar } from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const apiKeys = snakeCase.table(
  'spree_api_keys',
  {
    id: prefixedId(ID_PREFIXES.api_key).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    /** The channel a publishable key is limited to. */
    channelId: prefixedId(ID_PREFIXES.channel),
    keyType: varchar({ enum: API_KEY_TYPES }).notNull(),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    revokedByType: typeName<Actor>(),
    revokedById: polymorphicId(ACTOR_TYPES),
    /** The start of a secret key, to recognize it by. */
    tokenPrefix: varchar(),
    scopes: jsonb().$type<string[]>(),
    /** Whether requests come from a server, on behalf of many shoppers. */
    serverSide: boolean().notNull().default(true),
    lastUsedAt: timestamp(),
    revokedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.channelId),
    index().on(t.createdByType, t.createdById),
    index().on(t.keyType),
    index().on(t.revokedByType, t.revokedById),
    index().on(t.storeId),
    index().on(t.storeId, t.keyType),
  ],
)

export type ApiKey = typeof apiKeys.$inferSelect
export type ApiKeyId = ApiKey['id']
