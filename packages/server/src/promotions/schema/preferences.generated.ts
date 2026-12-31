// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const CALCULATOR_PREFERENCES = {
  promotion_action: {
    flat_percent_item_total: {
      flatPercent: { type: 'decimal', default: '0' },
    },
    flat_rate: {
      amount: { type: 'decimal', default: '0' },
      currency: { type: 'currency', nullable: true },
      applyOnlyOnFullPricedItems: { type: 'boolean', default: false },
    },
    flexi_rate: {
      firstItem: { type: 'decimal', default: '0' },
      additionalItem: { type: 'decimal', default: '0' },
      maxItems: { type: 'integer', default: 0 },
      currency: { type: 'currency', nullable: true },
      applyOnlyOnFullPricedItems: { type: 'boolean', default: false },
    },
    percent_on_line_item: {
      percent: { type: 'decimal', default: '0' },
      applyOnlyOnFullPricedItems: { type: 'boolean', default: false },
    },
    price_sack: {
      minimalAmount: { type: 'decimal', default: '0' },
      normalAmount: { type: 'decimal', default: '0' },
      discountAmount: { type: 'decimal', default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    tiered_flat_rate: {
      tiers: { type: 'object', properties: { threshold: 'decimal', value: 'decimal' }, list: true, default: [] },
      baseAmount: { type: 'decimal', default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    tiered_percent: {
      tiers: { type: 'object', properties: { threshold: 'decimal', value: 'decimal' }, list: true, default: [] },
      basePercent: { type: 'decimal', default: '0' },
    },
  },
  delivery_method: {
    digital_delivery: {
      amounts: { type: 'amounts', default: {} },
      amount: { type: 'decimal', nullable: true, default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    flat_percent_item_total: {
      flatPercent: { type: 'decimal', default: '0' },
    },
    flat_rate: {
      amounts: { type: 'amounts', default: {} },
      amount: { type: 'decimal', nullable: true, default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    flexi_rate: {
      firstItem: { type: 'decimal', default: '0' },
      additionalItem: { type: 'decimal', default: '0' },
      maxItems: { type: 'integer', default: 0 },
      currency: { type: 'currency', nullable: true },
    },
    per_item: {
      amounts: { type: 'amounts', default: {} },
      amount: { type: 'decimal', nullable: true, default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    price_sack: {
      minimalAmount: { type: 'decimal', default: '0' },
      normalAmount: { type: 'decimal', default: '0' },
      discountAmount: { type: 'decimal', default: '0' },
      currency: { type: 'currency', nullable: true },
    },
    shipping_calculator: {},
  },
} as const satisfies Declarations

/** The settings of each calculator, by its `type`. Add your own by declaration merging. */
export interface CalculatorPreferencesMap
  extends SettingsByType<(typeof CALCULATOR_PREFERENCES)[keyof typeof CALCULATOR_PREFERENCES]> {}

export const PROMOTION_RULE_PREFERENCES = {
  category: {
    matchPolicy: { type: 'string', values: ['any', 'all', 'none'], default: 'any' },
  },
  channel: {
    channelIds: { type: 'id', prefix: 'ch', list: true, default: [] },
  },
  collection: {
    matchPolicy: { type: 'string', values: ['any', 'all', 'none'], default: 'any' },
  },
  country: {
    countryCodes: { type: 'country', list: true, default: [] },
    countryId: { type: 'integer', nullable: true },
    countryCode: { type: 'country', nullable: true },
  },
  currency: {
    currency: { type: 'currency', nullable: true },
  },
  customer: {},
  customer_group: {
    customerGroupIds: { type: 'id', prefix: 'cg', list: true, default: [] },
  },
  customer_logged_in: {},
  first_order: {},
  item_total: {
    amountMin: { type: 'decimal', default: '100' },
    operatorMin: { type: 'string', default: '>' },
    amountMax: { type: 'decimal', nullable: true },
    operatorMax: { type: 'string', default: '<' },
  },
  market: {
    marketIds: { type: 'id', prefix: 'mkt', list: true, default: [] },
  },
  one_use_per_user: {},
  option_value: {
    matchPolicy: { type: 'string', values: ['any'], default: 'any' },
    eligibleValues: { type: 'id', prefix: 'optval', list: true, default: [] },
  },
  product: {
    matchPolicy: { type: 'string', values: ['any', 'all', 'none'], default: 'any' },
  },
  tag: {
    tags: { type: 'string', list: true, default: [] },
    matchPolicy: { type: 'string', values: ['any', 'all', 'none'], default: 'any' },
  },
} as const satisfies Declarations

/** The settings of each promotion rule, by its `type`. Add your own by declaration merging. */
export interface PromotionRulePreferencesMap extends SettingsByType<typeof PROMOTION_RULE_PREFERENCES> {}
