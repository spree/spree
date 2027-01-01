import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  snakeCase,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { integerEnum, metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

export const promotions = snakeCase.table(
  'spree_promotions',
  {
    id: prefixedId(ID_PREFIXES.promotion).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    code: varchar(),
    kind: integerEnum({ coupon_code: 0, automatic: 1 }).default('coupon_code'),
    promotionCategoryId: prefixedId(ID_PREFIXES.promotion_category),
    description: varchar(),
    usageLimit: integer(),
    matchPolicy: varchar().default('all'),
    path: varchar(),
    codePrefix: varchar(),
    numberOfCodes: integer(),
    multiCodes: boolean().default(false),
    advertise: boolean().default(false),
    expiresAt: timestamp(),
    startsAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.advertise),
    index().on(t.code),
    index().on(t.expiresAt),
    index().on(t.kind),
    index().on(t.path),
    index().on(t.promotionCategoryId),
    index().on(t.startsAt),
    index().on(t.storeId),
  ],
)

export type Promotion = typeof promotions.$inferSelect
export type PromotionId = Promotion['id']

export const promotionCategories = snakeCase.table('spree_promotion_categories', {
  id: prefixedId(ID_PREFIXES.promotion_category).primaryKey(),
  name: varchar(),
  code: varchar(),
  ...timestamps,
})

export type PromotionCategory = typeof promotionCategories.$inferSelect
export type PromotionCategoryId = PromotionCategory['id']

export const couponCodes = snakeCase.table(
  'spree_coupon_codes',
  {
    id: prefixedId(ID_PREFIXES.coupon_code).primaryKey(),
    code: varchar(),
    state: integerEnum({ unused: 0, used: 1 }).notNull().default('unused'),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    orderId: prefixedId(ID_PREFIXES.order),
    cartId: prefixedId(ID_PREFIXES.cart),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.cartId),
    uniqueIndex().on(t.code),
    index().on(t.deletedAt),
    index().on(t.orderId),
    index().on(t.promotionId),
    index().on(t.state),
  ],
)

export type CouponCode = typeof couponCodes.$inferSelect
export type CouponCodeId = CouponCode['id']

export const orderPromotions = snakeCase.table(
  'spree_order_promotions',
  {
    id: prefixedId(ID_PREFIXES.order_promotion).primaryKey(),
    orderId: prefixedId(ID_PREFIXES.order),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    cartId: prefixedId(ID_PREFIXES.cart),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.cartId),
    index().on(t.orderId),
    index().on(t.promotionId),
    uniqueIndex().on(t.promotionId, t.orderId),
  ],
)

export type OrderPromotion = typeof orderPromotions.$inferSelect
export type OrderPromotionId = OrderPromotion['id']
