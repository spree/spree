import { CAPTURE_METHODS, ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import {
  PAYMENT_METHOD_RULE_PREFERENCES,
  type PaymentMethodRulePreferencesMap,
} from './preferences.generated'

const PAYMENT_METHOD_TYPES = [
  'bogus',
  'check',
  'custom_payment_source_method',
  'store_credit',
] as const

export const paymentMethods = snakeCase.table(
  'spree_payment_methods',
  {
    id: prefixedId(ID_PREFIXES.payment_method).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    type: typeName(PAYMENT_METHOD_TYPES, {
      module: 'Spree::Gateway',
      family: 'Gateway',
      fullPath: true,
      classes: {
        check: 'Spree::PaymentMethod::Check',
        store_credit: 'Spree::PaymentMethod::StoreCredit',
      },
    }),
    description: text(),
    active: boolean(),
    position: integer(),
    captureMethod: varchar({ enum: CAPTURE_METHODS }),
    storefrontVisible: boolean().notNull(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [index().on(t.id, t.type), index().on(t.storeId)],
)

export type PaymentMethod = typeof paymentMethods.$inferSelect
export type PaymentMethodId = PaymentMethod['id']

const PAYMENT_METHOD_RULE_TYPES = [
  'channel_rule',
  'company_rule',
  'customer_group_rule',
  'market_rule',
  'order_total_rule',
] as const

export const paymentMethodRules = snakeCase.table(
  'spree_payment_method_rules',
  {
    id: prefixedId(ID_PREFIXES.payment_method_rule).primaryKey(),
    type: typeName(PAYMENT_METHOD_RULE_TYPES, { module: 'Spree::PaymentMethodRules' }).notNull(),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).notNull(),
    preferences: preferences<PreferencesByType<PaymentMethodRulePreferencesMap>>(
      PAYMENT_METHOD_RULE_PREFERENCES,
      'type',
    ),
    ...timestamps,
  },
  (t) => [index().on(t.paymentMethodId), uniqueIndex().on(t.paymentMethodId, t.type)],
)

export type PaymentMethodRule = typeof paymentMethodRules.$inferSelect
export type PaymentMethodRuleId = PaymentMethodRule['id']
