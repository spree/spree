// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const PAYMENT_METHOD_RULE_PREFERENCES = {
  channel_rule: {
    channelIds: { type: 'id', prefix: 'ch', list: true, default: [] },
  },
  company_rule: {
    companyIds: { type: 'id', prefix: 'comp', list: true, default: [] },
    companyOrdersOnly: { type: 'boolean', default: true },
  },
  customer_group_rule: {
    customerGroupIds: { type: 'id', prefix: 'cg', list: true, default: [] },
  },
  market_rule: {
    marketIds: { type: 'id', prefix: 'mkt', list: true, default: [] },
  },
  order_total_rule: {
    minTotals: { type: 'amounts', default: {} },
    maxTotals: { type: 'amounts', default: {} },
  },
} as const satisfies Declarations

/** The settings of each payment method rule, by its `type`. Add your own by declaration merging. */
export interface PaymentMethodRulePreferencesMap extends SettingsByType<typeof PAYMENT_METHOD_RULE_PREFERENCES> {}
