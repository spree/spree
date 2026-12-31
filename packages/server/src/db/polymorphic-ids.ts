import { ID_PREFIXES } from '@spree/core'
import { type Column, getTableName, type Table } from 'drizzle-orm'
import type { NodePgDatabase } from 'drizzle-orm/node-postgres'
import { polymorphicPrefixes } from './columns'

type Row = Record<string, unknown>
// Drizzle's types mark the table as internal.
type TableColumn = Column & { table: Table }

/** One selected value: a column at a path in the row, or a relation with columns of its own. */
interface Selected {
  field?: unknown
  fieldType?: string
  path?: string[]
  key?: string
  selection?: Selected[]
}

type MapRows = (rows: unknown[]) => unknown

interface MapperGenerators {
  rows(selected: Selected[], nullablePaths?: unknown): MapRows
  relationalRows(config: { selection: Selected[] }): MapRows
}

/**
 * Adds the prefix to a polymorphic id wherever its type is selected with it. A
 * column converts its own value only, so this runs when Drizzle has built the
 * row, for queries, relations and joins alike.
 */
export function prefixPolymorphicIds(db: NodePgDatabase): void {
  // Drizzle's types mark the dialect as internal.
  const { dialect } = db as unknown as { dialect: { mapperGenerators: MapperGenerators } }
  const { rows, relationalRows } = dialect.mapperGenerators

  dialect.mapperGenerators = {
    rows: (selected, nullablePaths) => finish(rows(selected, nullablePaths), prefixer(selected)),
    relationalRows: (config) => finish(relationalRows(config), prefixer(config.selection)),
  }
}

type Change = (row: Row) => void

function finish(map: MapRows, change: Change | undefined): MapRows {
  if (!change) return map

  return (rows) => {
    const mapped = map(rows)
    each(mapped, change)
    return mapped
  }
}

/** What to change in a row with this selection, or `undefined` when it has no such id. */
function prefixer(selected: Selected[]): Change | undefined {
  const changes: Change[] = []
  const pathOf = ({ path, key }: Selected) => path ?? [key as string]

  for (const item of selected) {
    const path = pathOf(item)

    if (item.selection) {
      const nested = prefixer(item.selection)
      if (nested) changes.push((row) => each(read(row, path), nested))
      continue
    }
    if (item.fieldType !== 'Column') continue

    const column = item.field as TableColumn
    const prefixes = prefixesOf(column)
    const type = prefixes && selected.find((other) => isTypeOf(column, other))
    if (!type) continue

    const typePath = pathOf(type)
    changes.push((row) => {
      const parent = read(row, path.slice(0, -1)) as Row | null
      const name = path.at(-1) as string
      const typeName = read(row, typePath) as string
      // An app's class can have the name of a property every object has.
      if (parent?.[name] && Object.hasOwn(prefixes, typeName)) {
        parent[name] = `${prefixes[typeName]}_${parent[name]}`
      }
    })
  }

  if (!changes.length) return undefined
  return (row) => {
    for (const change of changes) change(row)
  }
}

/** With `customer` for every staff id: an app's class that is both reads as `customer`. */
function prefixesOf(column: Column) {
  const prefixes = polymorphicPrefixes(column)
  if (!prefixes || !Object.hasOwn(prefixes, 'admin_user')) return prefixes
  return { customer: ID_PREFIXES.customer, ...prefixes }
}

/** `viewable_type` next to `viewable_id`, of the same table. */
function isTypeOf(id: TableColumn, { field, fieldType }: Selected): boolean {
  if (fieldType !== 'Column') return false

  const { name, table } = field as TableColumn
  return name === id.name.replace(/_id$/, '_type') && getTableName(table) === getTableName(id.table)
}

const read = (row: Row, path: string[]) =>
  path.reduce<unknown>((value, key) => (value as Row | null)?.[key], row)

function each(rows: unknown, change: Change): void {
  for (const row of [rows].flat()) if (row) change(row as Row)
}
