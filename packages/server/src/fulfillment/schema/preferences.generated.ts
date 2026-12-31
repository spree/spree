// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const DELIVERY_METHOD_RULE_PREFERENCES = {
  channel_rule: {
    channelIds: { type: 'id', prefix: 'ch', list: true, default: [] },
  },
  company_rule: {
    companyOrdersOnly: { type: 'boolean', default: true },
  },
  excluded_products_rule: {},
  item_total_rule: {
    minimumAmount: { type: 'decimal', nullable: true },
    maximumAmount: { type: 'decimal', nullable: true },
  },
  volume_rule: {
    minimumVolume: { type: 'decimal', nullable: true },
    maximumVolume: { type: 'decimal', nullable: true },
  },
  weight_rule: {
    minimumWeight: { type: 'decimal', nullable: true },
    maximumWeight: { type: 'decimal', nullable: true },
  },
} as const satisfies Declarations

/** The settings of each delivery method rule, by its `type`. Add your own by declaration merging. */
export interface DeliveryMethodRulePreferencesMap extends SettingsByType<typeof DELIVERY_METHOD_RULE_PREFERENCES> {}

export const ORDER_ROUTING_RULE_PREFERENCES = {
  default_location: {},
  minimize_splits: {},
  preferred_location: {},
} as const satisfies Declarations

/** The settings of each order routing rule, by its `type`. Add your own by declaration merging. */
export interface OrderRoutingRulePreferencesMap extends SettingsByType<typeof ORDER_ROUTING_RULE_PREFERENCES> {}
