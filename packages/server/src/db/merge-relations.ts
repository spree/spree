import {
  type EmptyRelations,
  is,
  Relation,
  type Table,
  type TableRelationalConfig,
} from 'drizzle-orm'
import type { customers } from '../customers/schema'
import type { adminUsers } from '../staff/schema'
import { relations as spreeRelations } from './relations'
import type { AdminUsersTable, CustomersTable } from './replaced-tables'

export type Tables = Record<string, Table>
export type AnyRelationsPart = Record<string, TableRelationalConfig>

type SpreeRelations = typeof spreeRelations
type UnionToIntersection<U> = (U extends unknown ? (value: U) => void : never) extends (
  value: infer I,
) => void
  ? I
  : never

type AddedRelations<Parts extends AnyRelationsPart[], Name> = UnionToIntersection<
  {
    [Index in keyof Parts]: Name extends keyof Parts[Index]
      ? Parts[Index][Name]['relations']
      : EmptyRelations
  }[number]
>

/** Spree's relations with the ones each part adds, table by table. */
export type MergedRelations<
  Schema extends Tables,
  Parts extends AnyRelationsPart[],
  Customers extends CustomersTable = typeof customers,
  AdminUsers extends AdminUsersTable = typeof adminUsers,
> = {
  [Name in keyof SpreeRelations | keyof Schema]: {
    table: Name extends 'customers'
      ? Customers
      : Name extends 'adminUsers'
        ? AdminUsers
        : Name extends keyof SpreeRelations
          ? SpreeRelations[Name]['table']
          : Schema[Name & keyof Schema]
    name: Name & string
    relations: (Name extends keyof SpreeRelations
      ? SpreeRelations[Name]['relations']
      : EmptyRelations) &
      AddedRelations<Parts, Name>
  }
}

/**
 * Drizzle combines relation parts with an object spread, so a part that adds one
 * relation to `products` would replace all of Spree's. This merges each table's
 * relations instead, and refuses a name that is already taken. `relations` are
 * Spree's own.
 */
export function mergeRelations<Schema extends Tables, Parts extends AnyRelationsPart[]>(
  ownTables?: Schema,
  parts: [...Parts] | [] = [],
  relations: SpreeRelations = spreeRelations,
): MergedRelations<Schema, Parts> {
  const merged: Record<string, TableRelationalConfig> = {}
  for (const [name, config] of Object.entries(relations)) {
    merged[name] = { ...config, relations: { ...config.relations } }
  }

  for (const [name, table] of Object.entries(ownTables ?? {})) {
    if (name in relations) throw new Error(`Spree already has a table named "${name}"`)
    merged[name] = { table, name, relations: {} }
  }

  for (const part of parts) {
    for (const [name, config] of Object.entries(part)) {
      const target = merged[name]
      if (!target) {
        throw new Error(
          `Relations were added to "${name}", which is missing from the schema option`,
        )
      }

      for (const [relationName, relation] of Object.entries(config.relations)) {
        if (relationName in target.relations) {
          throw new Error(`"${name}" already has a relation named "${relationName}"`)
        }
        refuseReplacedTable(`${name}.${relationName}`, relation, merged)
        target.relations[relationName] = relation
      }
    }
  }
  return merged as MergedRelations<Schema, Parts>
}

/** A part defined with Spree's customers or staff would join a table the app does not use. */
function refuseReplacedTable(
  name: string,
  relation: unknown,
  tables: Record<string, TableRelationalConfig>,
): void {
  if (!is(relation, Relation)) return

  const [sourceName] = name.split('.')
  const source = tables[sourceName as string]
  const target = tables[relation.targetTableName]
  const joinTable = tables[relation.through?.source[0]?._.tableName ?? '']
  const isReplaced =
    relation.sourceTable !== source?.table ||
    (target && relation.targetTable !== target.table) ||
    (joinTable && relation.throughTable !== joinTable.table)
  if (!isReplaced) return

  throw new Error(
    `The relation "${name}" was defined with other tables than the ones in use. Pass the same tables to defineRelationsPart: { ...schema, customers: yourTable }`,
  )
}
