// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const COLLECTION_RULE_PREFERENCES = {
  available_on: {},
  category: {
    includeDescendants: { type: 'boolean', default: false },
  },
  custom_field: {
    customFieldDefinitionId: { type: 'id', prefix: 'cfdef', nullable: true },
  },
  in_stock: {},
  price: {
    currency: { type: 'string', nullable: true },
  },
  product_type: {},
  sale: {
    currency: { type: 'string', nullable: true },
  },
  seller: {},
  tag: {},
  title: {},
} as const satisfies Declarations

/** The settings of each collection rule, by its `type`. Add your own by declaration merging. */
export interface CollectionRulePreferencesMap extends SettingsByType<typeof COLLECTION_RULE_PREFERENCES> {}

export const PRICE_RULE_PREFERENCES = {
  channel_rule: {
    channelIds: { type: 'id', prefix: 'ch', list: true, default: [] },
  },
  customer_group_rule: {
    customerGroupIds: { type: 'id', prefix: 'cg', list: true, default: [] },
  },
  market_rule: {
    marketIds: { type: 'id', prefix: 'mkt', list: true, default: [] },
  },
  user_rule: {
    userIds: { type: 'id', prefix: 'cust', list: true, default: [] },
  },
  volume_rule: {
    minQuantity: { type: 'integer', default: 1 },
    maxQuantity: { type: 'integer', nullable: true },
  },
  zone_rule: {},
} as const satisfies Declarations

/** The settings of each price rule, by its `type`. Add your own by declaration merging. */
export interface PriceRulePreferencesMap extends SettingsByType<typeof PRICE_RULE_PREFERENCES> {}
