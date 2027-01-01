import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps, typeName } from '../../db/columns'
import { paymentMethods } from './payment-methods'

/** A saved card. What a provider charges it with is not here. */
export const creditCards = snakeCase.table(
  'spree_credit_cards',
  {
    id: prefixedId(ID_PREFIXES.credit_card).primaryKey(),
    name: varchar(),
    customerId: prefixedId(ID_PREFIXES.customer),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method),
    gatewayCustomerId: prefixedId(ID_PREFIXES.gateway_customer),
    month: varchar(),
    year: varchar(),
    /** The brand: `visa`. */
    ccType: varchar(),
    lastDigits: varchar(),
    default: boolean().notNull().default(false),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.customerId),
    index().on(t.deletedAt),
    index().on(t.gatewayCustomerId),
    index().on(t.paymentMethodId),
  ],
)

export type CreditCard = typeof creditCards.$inferSelect
export type CreditCardId = CreditCard['id']

export const paymentSources = snakeCase.table(
  'spree_payment_sources',
  {
    id: prefixedId(ID_PREFIXES.payment_source).primaryKey(),
    /**
     * Read only: a filter finds nothing, since the classes are in the providers' gems and
     * two of them can have the same name. Filter on the payment method.
     */
    type: typeName(),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).references(() => paymentMethods.id),
    customerId: prefixedId(ID_PREFIXES.customer),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.customerId), index().on(t.paymentMethodId), index().on(t.type)],
)

export type PaymentSource = typeof paymentSources.$inferSelect
export type PaymentSourceId = PaymentSource['id']

/** Links a customer to their account at a payment provider. */
export const gatewayCustomers = snakeCase.table(
  'spree_gateway_customers',
  {
    id: prefixedId(ID_PREFIXES.gateway_customer).primaryKey(),
    paymentMethodId: prefixedId(ID_PREFIXES.payment_method).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customerId),
    uniqueIndex().on(t.customerId, t.paymentMethodId),
    index().on(t.paymentMethodId),
  ],
)

export type GatewayCustomer = typeof gatewayCustomers.$inferSelect
export type GatewayCustomerId = GatewayCustomer['id']
