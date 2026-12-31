import { type Column, getTableName, type Table } from 'drizzle-orm'
import type { NodePgDatabase } from 'drizzle-orm/node-postgres'

export type Row = Record<string, unknown>
// Drizzle's types mark the table as internal.
export type TableColumn = Column & { table: Table }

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

/** The other columns of the same table in a selection. */
export interface Siblings {
  /** Reads the column with this database name; `undefined` when it is not selected. */
  named(name: string): ((row: Row) => unknown) | undefined
  /** Whether the row of a joined table is missing. Only a selected column that is never null tells. */
  isMissing(row: Row): boolean
}

type NewValue = (value: unknown, row: Row) => unknown

/**
 * Changes the value of a column by what is selected with it. A column converts its
 * own value only, so this runs when Drizzle has built the row, for queries,
 * relations and joins alike. `changeFor` returns the change a column needs, if any.
 */
export function changeColumns(
  db: NodePgDatabase,
  changeFor: (column: TableColumn, siblings: Siblings) => NewValue | undefined,
): void {
  // Drizzle's types mark the dialect as internal.
  const { dialect } = db as unknown as { dialect: { mapperGenerators: MapperGenerators } }
  const { rows, relationalRows } = dialect.mapperGenerators

  /** What to change in a row with this selection, or `undefined` when there is nothing. */
  function changeOf(selected: Selected[]): ((row: Row) => void) | undefined {
    const changes = selected.flatMap((item) => {
      const path = pathOf(item)
      if (item.selection) {
        const nested = changeOf(item.selection)
        return nested ? [(row: Row) => each(read(row, path), nested)] : []
      }
      if (item.fieldType !== 'Column') return []

      const column = item.field as TableColumn
      const newValue = changeFor(column, siblingsOf(column, selected))
      if (!newValue) return []

      const name = path.at(-1) as string
      return [
        (row: Row) => {
          const parent = read(row, path.slice(0, -1)) as Row | null
          if (parent) parent[name] = newValue(parent[name], row)
        },
      ]
    })

    if (!changes.length) return undefined
    return (row) => {
      for (const change of changes) change(row)
    }
  }

  function finish(map: MapRows, selected: Selected[]): MapRows {
    const change = changeOf(selected)
    if (!change) return map

    return (values) => {
      const mapped = map(values)
      each(mapped, change)
      return mapped
    }
  }

  dialect.mapperGenerators = {
    rows: (selected, nullablePaths) => finish(rows(selected, nullablePaths), selected),
    relationalRows: (config) => finish(relationalRows(config), config.selection),
  }
}

function siblingsOf(column: TableColumn, selected: Selected[]): Siblings {
  const others = selected.filter(({ field, fieldType }) => {
    if (fieldType !== 'Column' || field === column) return false
    return getTableName((field as TableColumn).table) === getTableName(column.table)
  })
  const required = others.filter(({ field }) => (field as TableColumn).notNull).map(pathOf)

  return {
    named: (name) => {
      const other = others.find(({ field }) => (field as TableColumn).name === name)
      return other && ((row) => read(row, pathOf(other)))
    },
    isMissing: (row) => required.some((path) => read(row, path) === null),
  }
}

const pathOf = ({ path, key }: Selected) => path ?? [key as string]

const read = (row: Row, path: string[]) =>
  path.reduce<unknown>((value, key) => (value as Row | null)?.[key], row)

function each(rows: unknown, change: (row: Row) => void): void {
  for (const row of [rows].flat()) if (row) change(row as Row)
}
