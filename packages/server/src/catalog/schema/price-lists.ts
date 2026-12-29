import { ID_PREFIXES, MATCH_POLICIES, PRICE_LIST_STATUSES } from '@spree/core'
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
import { preferences, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'

export const priceLists = snakeCase.table(
  'spree_price_lists',
  {
    id: prefixedId(ID_PREFIXES.price_list).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    status: varchar({ enum: PRICE_LIST_STATUSES }).notNull(),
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

const PRICE_RULE_CLASSES = {
  channel_rule: 'Spree::PriceRules::ChannelRule',
  customer_group_rule: 'Spree::PriceRules::CustomerGroupRule',
  market_rule: 'Spree::PriceRules::MarketRule',
  user_rule: 'Spree::PriceRules::UserRule',
  volume_rule: 'Spree::PriceRules::VolumeRule',
  zone_rule: 'Spree::PriceRules::ZoneRule',
}

/** A condition a buyer meets to get the prices of a list. */
export const priceRules = snakeCase.table(
  'spree_price_rules',
  {
    id: prefixedId(ID_PREFIXES.price_rule).primaryKey(),
    type: typeName(PRICE_RULE_CLASSES).notNull(),
    priceListId: prefixedId(ID_PREFIXES.price_list).notNull(),
    preferences: preferences(),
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
