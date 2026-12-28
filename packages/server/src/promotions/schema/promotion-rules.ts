import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import { preferences, prefixedId, timestamps, typeName } from '../../db/columns'

const PROMOTION_RULE_CLASSES = {
  category: 'Spree::Promotion::Rules::Category',
  channel: 'Spree::Promotion::Rules::Channel',
  collection: 'Spree::Promotion::Rules::Collection',
  country: 'Spree::Promotion::Rules::Country',
  currency: 'Spree::Promotion::Rules::Currency',
  customer: 'Spree::Promotion::Rules::User',
  customer_group: 'Spree::Promotion::Rules::CustomerGroup',
  customer_logged_in: 'Spree::Promotion::Rules::UserLoggedIn',
  first_order: 'Spree::Promotion::Rules::FirstOrder',
  item_total: 'Spree::Promotion::Rules::ItemTotal',
  market: 'Spree::Promotion::Rules::Market',
  one_use_per_user: 'Spree::Promotion::Rules::OneUsePerUser',
  option_value: 'Spree::Promotion::Rules::OptionValue',
  product: 'Spree::Promotion::Rules::Product',
  tag: 'Spree::Promotion::Rules::Tag',
}

export const promotionRules = snakeCase.table(
  'spree_promotion_rules',
  {
    id: prefixedId(ID_PREFIXES.promotion_rule).primaryKey(),
    type: typeName(PROMOTION_RULE_CLASSES),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    preferences: preferences(),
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
