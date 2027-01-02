import type { Table } from 'drizzle-orm'
import type { PgColumn } from 'drizzle-orm/pg-core'
import type { customers } from '../customers/schema'
import type { adminUsers } from '../staff/schema'

/** A table with these columns of Spree's, which may have any others. */
type TableWith<Columns> = Table & {
  [Field in keyof Columns]: PgColumn & {
    _: { data: Columns[Field] extends PgColumn ? Columns[Field]['_']['data'] : never }
  }
}

/** A table that stands in for `spree_customers`, with the columns Spree's relations read. */
export type CustomersTable = TableWith<
  Pick<typeof customers, 'id' | 'storeId' | 'billAddressId' | 'shipAddressId'>
>

/** A table that stands in for `spree_admin_users`, with the column Spree's relations read. */
export type AdminUsersTable = TableWith<Pick<typeof adminUsers, 'id'>>

/** The table an app uses in place of one of Spree's. */
export interface ReplacedTable<Replacement extends Table> {
  table: Replacement
  /** The name of the Ruby class, as Rails stores it in type columns: `User`. */
  className: string
}
