import { COMMISSION_KINDS, ID_PREFIXES, type TaxabilityReason } from '@spree/core'
import { sql } from 'drizzle-orm'
import {
  boolean,
  index,
  integer,
  numeric,
  snakeCase,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import {
  COMMISSION_RULE_PREFERENCES,
  type CommissionRulePreferencesMap,
} from './preferences.generated'

/** What the marketplace keeps of a seller's sale. */
export const commissionRates = snakeCase.table(
  'spree_commission_rates',
  {
    id: prefixedId(ID_PREFIXES.commission_rate).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    code: varchar(),
    kind: varchar({ enum: COMMISSION_KINDS }).notNull(),
    enabled: boolean().notNull(),
    position: integer().notNull(),
    value: numeric({ precision: 10, scale: 5 }).notNull(),
    taxInclusive: boolean().notNull(),
    includeShipping: boolean().notNull(),
    commissionTaxRate: numeric({ precision: 8, scale: 5 }),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.code).where(sql`${t.deletedAt} is null`),
    index().on(t.storeId, t.enabled, t.position),
  ],
)

export type CommissionRate = typeof commissionRates.$inferSelect
export type CommissionRateId = CommissionRate['id']

/** What a commission rate charges in one currency. */
export const commissionRateValues = snakeCase.table(
  'spree_commission_rate_values',
  {
    id: prefixedId(ID_PREFIXES.commission_rate_value).primaryKey(),
    commissionRateId: prefixedId(ID_PREFIXES.commission_rate).notNull(),
    currency: varchar().notNull(),
    amount: money().notNull(),
    minAmount: money(),
    maxAmount: money(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.commissionRateId),
    uniqueIndex().on(t.commissionRateId, t.currency).where(sql`${t.deletedAt} is null`),
    index().on(t.deletedAt),
  ],
)

export type CommissionRateValue = typeof commissionRateValues.$inferSelect
export type CommissionRateValueId = CommissionRateValue['id']

const COMMISSION_RULE_TYPES = [
  'category_rule',
  'item_total_rule',
  'product_rule',
  'seller_rule',
] as const

/** A condition a sale must meet for the rate to apply. All of a rate's rules must hold. */
export const commissionRules = snakeCase.table(
  'spree_commission_rules',
  {
    id: prefixedId(ID_PREFIXES.commission_rule).primaryKey(),
    type: typeName(COMMISSION_RULE_TYPES, { module: 'Spree::CommissionRules' }).notNull(),
    commissionRateId: prefixedId(ID_PREFIXES.commission_rate).notNull(),
    preferences: preferences<PreferencesByType<CommissionRulePreferencesMap>>(
      COMMISSION_RULE_PREFERENCES,
      'type',
    ),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.commissionRateId),
    uniqueIndex().on(t.commissionRateId, t.type).where(sql`${t.deletedAt} is null`),
    index().on(t.deletedAt),
  ],
)

export type CommissionRule = typeof commissionRules.$inferSelect
export type CommissionRuleId = CommissionRule['id']

export const commissionRuleProducts = snakeCase.table(
  'spree_commission_rule_products',
  {
    commissionRuleId: prefixedId(ID_PREFIXES.commission_rule).notNull(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.commissionRuleId),
    uniqueIndex().on(t.commissionRuleId, t.productId).where(sql`${t.deletedAt} is null`),
    index().on(t.deletedAt),
    index().on(t.productId),
  ],
)

export type CommissionRuleProduct = typeof commissionRuleProducts.$inferSelect

/** The commission charged on a line or a fulfillment of an order. */
export const commissionLines = snakeCase.table(
  'spree_commission_lines',
  {
    id: prefixedId(ID_PREFIXES.commission_line).primaryKey(),
    kind: varchar({ enum: COMMISSION_KINDS }).notNull(),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    sellerId: prefixedId(ID_PREFIXES.seller).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    fulfillmentId: prefixedId(ID_PREFIXES.fulfillment),
    commissionRateId: prefixedId(ID_PREFIXES.commission_rate),
    rate: numeric({ precision: 8, scale: 5 }).notNull(),
    amount: money().notNull(),
    taxAmount: money().notNull(),
    taxRate: numeric({ precision: 8, scale: 5 }).notNull(),
    total: money().notNull(),
    currency: varchar().notNull(),
    taxabilityReason: varchar().$type<TaxabilityReason>(),
    countryCode: varchar(),
    stateCode: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.commissionRateId),
    index().on(t.countryCode, t.stateCode),
    uniqueIndex().on(t.fulfillmentId),
    uniqueIndex().on(t.lineItemId),
    index().on(t.orderId),
    index().on(t.sellerId),
    index().on(t.sellerId, t.createdAt),
    index().on(t.taxabilityReason),
  ],
)

export type CommissionLine = typeof commissionLines.$inferSelect
export type CommissionLineId = CommissionLine['id']
