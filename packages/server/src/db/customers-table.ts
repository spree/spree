import type { Table } from 'drizzle-orm'
import type { PgColumn } from 'drizzle-orm/pg-core'
import type { customers } from '../customers/schema'

/** The columns Spree's relations read. */
type Required = 'id' | 'storeId' | 'billAddressId' | 'shipAddressId'

/**
 * A table that stands in for `spree_customers`, with Spree's names for the fields
 * Spree reads. It may leave out the other ones and have more of its own.
 */
export type CustomersTable = Table & {
  [Field in Required]: PgColumn & { _: { data: (typeof customers)[Field]['_']['data'] } }
}

/** What an app that replaced `Spree.customer_class` tells the models about it. */
export interface ReplacedCustomers<Customers extends CustomersTable> {
  table: Customers
  /** The name of the Ruby class, as Rails stores it in type columns: `User`. */
  className: string
}
