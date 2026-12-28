import { CAPTURE_METHODS, ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  metadata,
  preferences,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

const PAYMENT_METHOD_CLASSES = {
  bogus: 'Spree::Gateway::Bogus',
  check: 'Spree::PaymentMethod::Check',
  custom_payment_source_method: 'Spree::Gateway::CustomPaymentSourceMethod',
  store_credit: 'Spree::PaymentMethod::StoreCredit',
  // From Spree's own gems.
  adyen: 'SpreeAdyen::Gateway',
  paypal_checkout: 'SpreePaypalCheckout::Gateway',
  stripe: 'SpreeStripe::Gateway',
}

export const paymentMethods = snakeCase.table(
  'spree_payment_methods',
  {
    id: prefixedId(ID_PREFIXES.payment_method).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    type: typeName(PAYMENT_METHOD_CLASSES),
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

const PAYMENT_METHOD_RULE_CLASSES = {
  channel_rule: 'Spree::PaymentMethodRules::ChannelRule',
  company_rule: 'Spree::PaymentMethodRules::CompanyRule',
  customer_group_rule: 'Spree::PaymentMethodRules::CustomerGroupRule',
  market_rule: 'Spree::PaymentMethodRules::MarketRule',
  order_total_rule: 'Spree::PaymentMethodRules::OrderTotalRule',
}

export const paymentMethodRules = snakeCase.table(
  'spree_payment_method_rules',
  {
    id: prefixedId(ID_PREFIXES.payment_method_rule).primaryKey(),
    type: typeName(PAYMENT_METHOD_RULE_CLASSES).notNull(),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).notNull(),
    preferences: preferences(),
    ...timestamps,
  },
  (t) => [index().on(t.paymentMethodId), uniqueIndex().on(t.paymentMethodId, t.type)],
)

export type PaymentMethodRule = typeof paymentMethodRules.$inferSelect
export type PaymentMethodRuleId = PaymentMethodRule['id']
