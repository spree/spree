// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import { z } from 'zod'
import { boolean, decimal, id, integer, orNull } from '../../db/stored-values'

/** The settings of each commission rule, by its `type`. */
export const commissionRulePreferences = {
  category_rule: z.object({
    categoryIds: z.array(id('ctg')).default(() => []),
  }),
  item_total_rule: z.object({
    minAmount: orNull(decimal()).default(null),
    maxAmount: orNull(decimal()).default(null),
  }),
  product_rule: z.object({}),
  seller_rule: z.object({
    sellerIds: z.array(id('sel')).default(() => []),
  }),
}

/** The settings of each seller requirement, by its `type`. */
export const sellerRequirementPreferences = {
  accept_terms: z.object({
    termsBody: z.string().nullable().default(null),
    termsEffectiveFrom: z.string().nullable().default(null),
    termsUrl: z.string().nullable().default(null),
  }),
  attestation: z.object({}),
  billing_address: z.object({}),
  complete_profile: z.object({
    requireAbout: boolean().default(true),
    requireLogo: boolean().default(true),
    requireCoverPhoto: boolean().default(false),
    requireContactEmail: boolean().default(false),
  }),
  delivery_method: z.object({}),
  document: z.object({}),
  minimum_products: z.object({
    minimumCount: integer().default(1),
  }),
  operator_review: z.object({}),
  package_type: z.object({}),
  payout_account: z.object({}),
  policy: z.object({}),
  required_custom_fields: z.object({}),
  returns_address: z.object({}),
}
