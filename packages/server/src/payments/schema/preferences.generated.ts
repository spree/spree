// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import { z } from 'zod'
import { amounts, boolean, id } from '../../db/stored-values'

/** The settings of each payment method rule, by its `type`. */
export const paymentMethodRulePreferences = {
  channel_rule: z.object({
    channelIds: z.array(id('ch')).default(() => []),
  }),
  company_rule: z.object({
    companyIds: z.array(id('comp')).default(() => []),
    companyOrdersOnly: boolean().default(true),
  }),
  customer_group_rule: z.object({
    customerGroupIds: z.array(id('cg')).default(() => []),
  }),
  market_rule: z.object({
    marketIds: z.array(id('mkt')).default(() => []),
  }),
  order_total_rule: z.object({
    minTotals: amounts().default(() => ({})),
    maxTotals: amounts().default(() => ({})),
  }),
}
