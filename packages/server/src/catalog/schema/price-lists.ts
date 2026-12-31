import { ID_PREFIXES, MATCH_POLICIES, PRICE_LIST_STATUSES, type PriceListStatus } from '@spree/core'
import { sql } from 'drizzle-orm'
import {
  boolean,
  index,
  integer,
  numeric,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import { PRICE_RULE_PREFERENCES, type PriceRulePreferencesMap } from './preferences.generated'

export const priceLists = snakeCase.table(
  'spree_price_lists',
  {
    id: prefixedId(ID_PREFIXES.price_list).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    status: varchar({ enum: PRICE_LIST_STATUSES }).$type<PriceListStatus>().notNull(),
    catalogId: prefixedId(ID_PREFIXES.catalog),
    description: text(),
    position: integer().notNull(),
    matchPolicy: varchar({ enum: MATCH_POLICIES }).notNull(),
    priceAdjustmentPercentage: numeric({ precision: 6, scale: 3 }),
    adjustCompareAt: boolean().notNull(),
    startsAt: timestamp(),
    endsAt: timestamp(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    uniqueIndex().on(t.catalogId).where(sql`${t.catalogId} is not null and ${t.deletedAt} is null`),
    index().on(t.deletedAt),
    index().on(t.position),
    index().on(t.startsAt, t.endsAt),
    index().on(t.status),
    index().on(t.storeId),
    index().on(t.storeId, t.status, t.position),
  ],
)

export type PriceList = typeof priceLists.$inferSelect
export type PriceListId = PriceList['id']

const PRICE_RULE_TYPES = [
  'channel_rule',
  'customer_group_rule',
  'market_rule',
  'user_rule',
  'volume_rule',
  'zone_rule',
] as const

/** A condition a buyer meets to get the prices of a list. */
export const priceRules = snakeCase.table(
  'spree_price_rules',
  {
    id: prefixedId(ID_PREFIXES.price_rule).primaryKey(),
    type: typeName(PRICE_RULE_TYPES, { module: 'Spree::PriceRules' }).notNull(),
    priceListId: prefixedId(ID_PREFIXES.price_list).notNull(),
    preferences: preferences<PreferencesByType<PriceRulePreferencesMap>>(
      PRICE_RULE_PREFERENCES,
      'type',
    ),
    ...timestamps,
  },
  (t) => [index().on(t.priceListId), uniqueIndex().on(t.priceListId, t.type), index().on(t.type)],
)

export type PriceRule = typeof priceRules.$inferSelect
export type PriceRuleId = PriceRule['id']

export const priceAdjustmentTiers = snakeCase.table(
  'spree_price_adjustment_tiers',
  {
    id: prefixedId(ID_PREFIXES.price_adjustment_tier).primaryKey(),
    priceListId: prefixedId(ID_PREFIXES.price_list).notNull(),
    minQuantity: integer().notNull(),
    percentage: numeric({ precision: 6, scale: 3 }).notNull(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.priceListId, t.minQuantity)],
)

export type PriceAdjustmentTier = typeof priceAdjustmentTiers.$inferSelect
export type PriceAdjustmentTierId = PriceAdjustmentTier['id']
