// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const COMMISSION_RULE_PREFERENCES = {
  category_rule: {
    categoryIds: { type: 'id', prefix: 'ctg', list: true, default: [] },
  },
  item_total_rule: {
    minAmount: { type: 'decimal', nullable: true },
    maxAmount: { type: 'decimal', nullable: true },
  },
  product_rule: {},
  seller_rule: {
    sellerIds: { type: 'id', prefix: 'sel', list: true, default: [] },
  },
} as const satisfies Declarations

/** The settings of each commission rule, by its `type`. Add your own by declaration merging. */
export interface CommissionRulePreferencesMap extends SettingsByType<typeof COMMISSION_RULE_PREFERENCES> {}

export const SELLER_REQUIREMENT_PREFERENCES = {
  accept_terms: {
    termsBody: { type: 'string', nullable: true },
    termsEffectiveFrom: { type: 'string', nullable: true },
    termsUrl: { type: 'string', nullable: true },
  },
  attestation: {},
  billing_address: {},
  complete_profile: {
    requireAbout: { type: 'boolean', default: true },
    requireLogo: { type: 'boolean', default: true },
    requireCoverPhoto: { type: 'boolean', default: false },
    requireContactEmail: { type: 'boolean', default: false },
  },
  delivery_method: {},
  document: {},
  minimum_products: {
    minimumCount: { type: 'integer', default: 1 },
  },
  operator_review: {},
  package_type: {},
  payout_account: {},
  policy: {},
  required_custom_fields: {},
  returns_address: {},
} as const satisfies Declarations

/** The settings of each seller requirement, by its `type`. Add your own by declaration merging. */
export interface SellerRequirementPreferencesMap extends SettingsByType<typeof SELLER_REQUIREMENT_PREFERENCES> {}
