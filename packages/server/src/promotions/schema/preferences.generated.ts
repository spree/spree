// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { CountryCode, CurrencyCode } from '@spree/core'
import { z } from 'zod'
import { amounts, boolean, code, decimal, id, integer, oneOf, orNull } from '../../db/stored-values'

/** The settings of each calculator, by its `calculableType` and its `type`. */
export const calculatorPreferences = {
  promotion_action: {
    flat_percent_item_total: z.object({
      flatPercent: decimal().default('0'),
    }),
    flat_rate: z.object({
      amount: decimal().default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
      applyOnlyOnFullPricedItems: boolean().default(false),
    }),
    flexi_rate: z.object({
      firstItem: decimal().default('0'),
      additionalItem: decimal().default('0'),
      maxItems: integer().default(0),
      currency: orNull(code<CurrencyCode>()).default(null),
      applyOnlyOnFullPricedItems: boolean().default(false),
    }),
    percent_on_line_item: z.object({
      percent: decimal().default('0'),
      applyOnlyOnFullPricedItems: boolean().default(false),
    }),
    price_sack: z.object({
      minimalAmount: decimal().default('0'),
      normalAmount: decimal().default('0'),
      discountAmount: decimal().default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    tiered_flat_rate: z.object({
      tiers: z.array(z.object({ threshold: decimal(), value: decimal() })).default(() => []),
      baseAmount: decimal().default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    tiered_percent: z.object({
      tiers: z.array(z.object({ threshold: decimal(), value: decimal() })).default(() => []),
      basePercent: decimal().default('0'),
    }),
  },
  delivery_method: {
    digital_delivery: z.object({
      amounts: amounts().default(() => ({})),
      amount: orNull(decimal()).default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    flat_percent_item_total: z.object({
      flatPercent: decimal().default('0'),
    }),
    flat_rate: z.object({
      amounts: amounts().default(() => ({})),
      amount: orNull(decimal()).default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    flexi_rate: z.object({
      firstItem: decimal().default('0'),
      additionalItem: decimal().default('0'),
      maxItems: integer().default(0),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    per_item: z.object({
      amounts: amounts().default(() => ({})),
      amount: orNull(decimal()).default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    price_sack: z.object({
      minimalAmount: decimal().default('0'),
      normalAmount: decimal().default('0'),
      discountAmount: decimal().default('0'),
      currency: orNull(code<CurrencyCode>()).default(null),
    }),
    shipping_calculator: z.object({}),
  },
}

/** The settings of each promotion rule, by its `type`. */
export const promotionRulePreferences = {
  category: z.object({
    matchPolicy: oneOf(['any', 'all', 'none'], 'any'),
  }),
  channel: z.object({
    channelIds: z.array(id('ch')).default(() => []),
  }),
  collection: z.object({
    matchPolicy: oneOf(['any', 'all', 'none'], 'any'),
  }),
  country: z.object({
    countryCodes: z.array(code<CountryCode>()).default(() => []),
    countryId: orNull(integer()).default(null),
    countryCode: orNull(code<CountryCode>()).default(null),
  }),
  currency: z.object({
    currency: orNull(code<CurrencyCode>()).default(null),
  }),
  customer: z.object({}),
  customer_group: z.object({
    customerGroupIds: z.array(id('cg')).default(() => []),
  }),
  customer_logged_in: z.object({}),
  first_order: z.object({}),
  item_total: z.object({
    amountMin: decimal().default('100'),
    operatorMin: z.string().default('>'),
    amountMax: orNull(decimal()).default(null),
    operatorMax: z.string().default('<'),
  }),
  market: z.object({
    marketIds: z.array(id('mkt')).default(() => []),
  }),
  one_use_per_user: z.object({}),
  option_value: z.object({
    matchPolicy: oneOf(['any'], 'any'),
    eligibleValues: z.array(id('optval')).default(() => []),
  }),
  product: z.object({
    matchPolicy: oneOf(['any', 'all', 'none'], 'any'),
  }),
  tag: z.object({
    tags: z.array(z.string()).default(() => []),
    matchPolicy: oneOf(['any', 'all', 'none'], 'any'),
  }),
}
