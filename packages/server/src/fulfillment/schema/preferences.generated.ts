// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import { z } from 'zod'
import { boolean, decimal, id, orNull } from '../../db/stored-values'

/** The settings of each delivery method rule, by its `type`. */
export const deliveryMethodRulePreferences = {
  channel_rule: z.object({
    channelIds: z.array(id('ch')).default(() => []),
  }),
  company_rule: z.object({
    companyOrdersOnly: boolean().default(true),
  }),
  excluded_products_rule: z.object({}),
  item_total_rule: z.object({
    minimumAmount: orNull(decimal()).default(null),
    maximumAmount: orNull(decimal()).default(null),
  }),
  volume_rule: z.object({
    minimumVolume: orNull(decimal()).default(null),
    maximumVolume: orNull(decimal()).default(null),
  }),
  weight_rule: z.object({
    minimumWeight: orNull(decimal()).default(null),
    maximumWeight: orNull(decimal()).default(null),
  }),
}

/** The settings of each order routing rule, by its `type`. */
export const orderRoutingRulePreferences = {
  default_location: z.object({}),
  minimize_splits: z.object({}),
  preferred_location: z.object({}),
}
