// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import { z } from 'zod'
import { boolean, id, integer, orNull } from '../../db/stored-values'

/** The settings of each collection rule, by its `type`. */
export const collectionRulePreferences = {
  available_on: z.object({}),
  category: z.object({
    includeDescendants: boolean().default(false),
  }),
  custom_field: z.object({
    customFieldDefinitionId: orNull(id('cfdef')).default(null),
  }),
  in_stock: z.object({}),
  price: z.object({
    currency: z.string().nullable().default(null),
  }),
  product_type: z.object({}),
  sale: z.object({
    currency: z.string().nullable().default(null),
  }),
  seller: z.object({}),
  tag: z.object({}),
  title: z.object({}),
}

/** The settings of each price rule, by its `type`. */
export const priceRulePreferences = {
  channel_rule: z.object({
    channelIds: z.array(id('ch')).default(() => []),
  }),
  customer_group_rule: z.object({
    customerGroupIds: z.array(id('cg')).default(() => []),
  }),
  market_rule: z.object({
    marketIds: z.array(id('mkt')).default(() => []),
  }),
  user_rule: z.object({
    userIds: z.array(id('cust')).default(() => []),
  }),
  volume_rule: z.object({
    minQuantity: integer().default(1),
    maxQuantity: orNull(integer()).default(null),
  }),
  zone_rule: z.object({}),
}
