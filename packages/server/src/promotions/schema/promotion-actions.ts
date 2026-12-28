import { ID_PREFIXES } from '@spree/core'
import { index, integer, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import {
  polymorphicId,
  preferences,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

const PROMOTION_ACTION_CLASSES = {
  create_adjustment: 'Spree::Promotion::Actions::CreateAdjustment',
  create_item_adjustments: 'Spree::Promotion::Actions::CreateItemAdjustments',
  create_line_items: 'Spree::Promotion::Actions::CreateLineItems',
  free_shipping: 'Spree::Promotion::Actions::FreeShipping',
}

export const promotionActions = snakeCase.table(
  'spree_promotion_actions',
  {
    id: prefixedId(ID_PREFIXES.promotion_action).primaryKey(),
    type: typeName(PROMOTION_ACTION_CLASSES),
    promotionId: prefixedId(ID_PREFIXES.promotion),
    position: integer(),
    createdAt: timestamp(),
    updatedAt: timestamp(),
    ...softDelete,
  },
  (t) => [index().on(t.deletedAt), index().on(t.id, t.type), index().on(t.promotionId)],
)

export type PromotionAction = typeof promotionActions.$inferSelect
export type PromotionActionId = PromotionAction['id']

export const promotionActionLineItems = snakeCase.table(
  'spree_promotion_action_line_items',
  {
    promotionActionId: prefixedId(ID_PREFIXES.promotion_action),
    variantId: prefixedId(ID_PREFIXES.variant),
    quantity: integer(),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.promotionActionId),
    uniqueIndex().on(t.promotionActionId, t.variantId),
    index().on(t.variantId),
  ],
)

export type PromotionActionLineItem = typeof promotionActionLineItems.$inferSelect

const CALCULATOR_CLASSES = {
  digital_delivery: 'Spree::Calculator::Shipping::DigitalDelivery',
  flat_percent_item_total: 'Spree::Calculator::Shipping::FlatPercentItemTotal',
  flat_rate: 'Spree::Calculator::Shipping::FlatRate',
  flexi_rate: 'Spree::Calculator::Shipping::FlexiRate',
  per_item: 'Spree::Calculator::Shipping::PerItem',
  percent_on_line_item: 'Spree::Calculator::PercentOnLineItem',
  price_sack: 'Spree::Calculator::Shipping::PriceSack',
  tiered_flat_rate: 'Spree::Calculator::TieredFlatRate',
  tiered_percent: 'Spree::Calculator::TieredPercent',
}

/** Works out an amount: the price of a delivery method, or what a promotion takes off. */
export const calculators = snakeCase.table(
  'spree_calculators',
  {
    id: prefixedId(ID_PREFIXES.calculator).primaryKey(),
    /**
     * Promotions and delivery methods each have a `flat_rate`, `flexi_rate`, `price_sack` and
     * `flat_percent_item_total` of their own. A filter on one of these finds only those of
     * delivery methods: for a promotion, filter on `calculableType` and compare the type in
     * the rows it returns.
     */
    type: typeName(CALCULATOR_CLASSES),
    calculableType: typeName<'delivery_method' | 'promotion_action'>(),
    calculableId: polymorphicId(['delivery_method', 'promotion_action']),
    preferences: preferences(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.calculableId, t.calculableType),
    index().on(t.deletedAt),
    index().on(t.id, t.type),
  ],
)

export type Calculator = typeof calculators.$inferSelect
export type CalculatorId = Calculator['id']
