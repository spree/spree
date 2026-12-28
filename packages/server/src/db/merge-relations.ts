import type { EmptyRelations, Table, TableRelationalConfig } from 'drizzle-orm'
import { relations } from './relations'
import { schema } from './schema'

export type Tables = Record<string, Table>
export type AnyRelationsPart = Record<string, TableRelationalConfig>

type SpreeRelations = typeof relations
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
export type MergedRelations<Schema extends Tables, Parts extends AnyRelationsPart[]> = {
  [Name in keyof SpreeRelations | keyof Schema]: {
    table: Name extends keyof SpreeRelations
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
 * relations instead, and refuses a name that is already taken.
 */
export function mergeRelations<Schema extends Tables, Parts extends AnyRelationsPart[]>(
  ownTables?: Schema,
  parts: [...Parts] | [] = [],
): MergedRelations<Schema, Parts> {
  const merged: Record<string, TableRelationalConfig> = {}
  for (const [name, config] of Object.entries(relations)) {
    merged[name] = { ...config, relations: { ...config.relations } }
  }

  for (const [name, table] of Object.entries(ownTables ?? {})) {
    if (name in schema) throw new Error(`Spree already has a table named "${name}"`)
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
        target.relations[relationName] = relation
      }
    }
  }
  return merged as MergedRelations<Schema, Parts>
}
