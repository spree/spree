import { ID_PREFIXES } from '@spree/core'
import { index, integer, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import { CALCULATOR_PREFERENCES, type CalculatorPreferencesMap } from './preferences.generated'

const PROMOTION_ACTION_TYPES = [
  'create_adjustment',
  'create_item_adjustments',
  'create_line_items',
  'free_shipping',
] as const

export const promotionActions = snakeCase.table(
  'spree_promotion_actions',
  {
    id: prefixedId(ID_PREFIXES.promotion_action).primaryKey(),
    type: typeName(PROMOTION_ACTION_TYPES, { module: 'Spree::Promotion::Actions' }),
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

const CALCULATOR_TYPES = [
  'digital_delivery',
  'flat_percent_item_total',
  'flat_rate',
  'flexi_rate',
  'per_item',
  'percent_on_line_item',
  'price_sack',
  'tiered_flat_rate',
  'tiered_percent',
] as const

/** Works out an amount: the price of a delivery method, or what a promotion takes off. */
export const calculators = snakeCase.table(
  'spree_calculators',
  {
    id: prefixedId(ID_PREFIXES.calculator).primaryKey(),
    /**
     * Promotions and delivery methods each have a `flat_rate`, `flexi_rate`, `price_sack` and
     * `flat_percent_item_total` of their own. A filter on one of these finds only those of
     * delivery methods; for a promotion, use the class name: `Spree::Calculator::FlatRate`.
     */
    type: typeName(CALCULATOR_TYPES, {
      module: 'Spree::Calculator::Shipping',
      classes: {
        percent_on_line_item: 'Spree::Calculator::PercentOnLineItem',
        tiered_flat_rate: 'Spree::Calculator::TieredFlatRate',
        tiered_percent: 'Spree::Calculator::TieredPercent',
      },
    }),
    calculableType: typeName<'delivery_method' | 'promotion_action'>(),
    calculableId: polymorphicId(['delivery_method', 'promotion_action']),
    preferences: preferences<PreferencesByType<CalculatorPreferencesMap>>(
      CALCULATOR_PREFERENCES,
      'calculable_type',
      'type',
    ),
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
