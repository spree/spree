import { ID_PREFIXES } from '@spree/core'
import type { Column } from 'drizzle-orm'
import type { NodePgDatabase } from 'drizzle-orm/node-postgres'
import { polymorphicPrefixes } from './columns'
import { changeColumns } from './rows'

/** Adds the prefix to a polymorphic id wherever its type is selected with it. */
export function prefixPolymorphicIds(db: NodePgDatabase): void {
  changeColumns(db, (column, siblings) => {
    const prefixes = prefixesOf(column)
    // `viewable_type` next to `viewable_id`.
    const typeOf = prefixes && siblings.named(column.name.replace(/_id$/, '_type'))
    if (!typeOf) return undefined

    return (id, row) => {
      const type = typeOf(row) as string
      // An app's class can have the name of a property every object has.
      return id && Object.hasOwn(prefixes, type) ? `${prefixes[type]}_${id}` : id
    }
  })
}

/** With `customer` for every staff id: an app's class that is both reads as `customer`. */
function prefixesOf(column: Column) {
  const prefixes = polymorphicPrefixes(column)
  if (!prefixes || !Object.hasOwn(prefixes, 'admin_user')) return prefixes
  return { customer: ID_PREFIXES.customer, ...prefixes }
}
