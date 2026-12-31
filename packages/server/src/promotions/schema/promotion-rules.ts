import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import {
  PROMOTION_RULE_PREFERENCES,
  type PromotionRulePreferencesMap,
} from './preferences.generated'

const PROMOTION_RULE_TYPES = [
  'category',
  'channel',
  'collection',
  'country',
  'currency',
  'customer',
  'customer_group',
  'customer_logged_in',
  'first_order',
  'item_total',
  'market',
  'one_use_per_user',
  'option_value',
  'product',
  'tag',
] as const

export const promotionRules = snakeCase.table(
  'spree_promotion_rules',
  {
    id: prefixedId(ID_PREFIXES.promotion_rule).primaryKey(),
    type: typeName(PROMOTION_RULE_TYPES, {
      module: 'Spree::Promotion::Rules',
      classes: {
        customer: 'Spree::Promotion::Rules::User',
        customer_logged_in: 'Spree::Promotion::Rules::UserLoggedIn',
      },
    }),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    preferences: preferences<PreferencesByType<PromotionRulePreferencesMap>>(
      PROMOTION_RULE_PREFERENCES,
      'type',
    ),
    ...timestamps,
  },
  (t) => [index().on(t.promotionId), uniqueIndex().on(t.promotionId, t.type)],
)

export type PromotionRule = typeof promotionRules.$inferSelect
export type PromotionRuleId = PromotionRule['id']

export const productPromotionRules = snakeCase.table(
  'spree_product_promotion_rules',
  {
    productId: prefixedId(ID_PREFIXES.product),
    promotionRuleId: prefixedId(ID_PREFIXES.promotion_rule),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.productId),
    uniqueIndex().on(t.productId, t.promotionRuleId),
    index().on(t.promotionRuleId, t.productId),
  ],
)

export type ProductPromotionRule = typeof productPromotionRules.$inferSelect

export const promotionRuleCategories = snakeCase.table(
  'spree_promotion_rule_categories',
  {
    categoryId: prefixedId(ID_PREFIXES.category),
    promotionRuleId: prefixedId(ID_PREFIXES.promotion_rule),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.categoryId),
    uniqueIndex().on(t.categoryId, t.promotionRuleId),
    index().on(t.promotionRuleId),
  ],
)

export type PromotionRuleCategory = typeof promotionRuleCategories.$inferSelect

export const promotionRuleCollections = snakeCase.table(
  'spree_promotion_rule_collections',
  {
    promotionRuleId: prefixedId(ID_PREFIXES.promotion_rule).notNull(),
    collectionId: prefixedId(ID_PREFIXES.collection).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.collectionId),
    index().on(t.promotionRuleId),
    uniqueIndex().on(t.promotionRuleId, t.collectionId),
  ],
)

export type PromotionRuleCollection = typeof promotionRuleCollections.$inferSelect

export const promotionRuleUsers = snakeCase.table(
  'spree_promotion_rule_users',
  {
    customerId: prefixedId(ID_PREFIXES.customer),
    promotionRuleId: prefixedId(ID_PREFIXES.promotion_rule),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    uniqueIndex().on(t.customerId, t.promotionRuleId),
    index().on(t.customerId, t.promotionRuleId),
    index().on(t.promotionRuleId),
  ],
)

export type PromotionRuleUser = typeof promotionRuleUsers.$inferSelect
