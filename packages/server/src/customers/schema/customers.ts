import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

/**
 * Spree's customer table. An app that replaced the customer model with
 * `Spree.customer_class` passes its own table to `createReadOnlyDb`.
 */
export const customers = snakeCase.table(
  'spree_customers',
  {
    id: prefixedId(ID_PREFIXES.customer).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    email: varchar().notNull(),
    firstName: varchar(),
    lastName: varchar(),
    phone: varchar(),
    selectedLocale: varchar(),
    billAddressId: prefixedId(ID_PREFIXES.address),
    shipAddressId: prefixedId(ID_PREFIXES.address),
    acceptsEmailMarketing: boolean().notNull().default(false),
    /** When the customer confirmed that they read mail at `email`. */
    emailConfirmedAt: timestamp(),
    emailMarketingConsentUpdatedAt: timestamp(),
    emailMarketingConsentSource: varchar(),
    internalNote: text(),
    /** When the customer's personal data was erased. */
    anonymizedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.acceptsEmailMarketing),
    index().on(t.anonymizedAt),
    index().on(t.billAddressId),
    index().on(t.shipAddressId),
    uniqueIndex().on(t.storeId, t.email),
  ],
)

export type Customer = typeof customers.$inferSelect
export type CustomerId = Customer['id']
