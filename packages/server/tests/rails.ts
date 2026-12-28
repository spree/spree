import { type Column, getColumns, getTableName } from 'drizzle-orm'
import facts from '../schemas/rails.json'
import { relations } from '../src/db/relations'

// What Rails knows about the covered tables, and how its names map to the models.

export interface RailsColumn {
  name: string
  type: string
  null: boolean
  references?: string
  /** The types a polymorphic key can point at, with the id prefix of each. */
  polymorphic?: Record<string, string>
  stores_class_name?: boolean
  values?: string[]
}

export interface RailsAssociation {
  name: string
  kind?: 'belongs_to' | 'has_one' | 'has_many'
  target?: string
  through?: string
  foreign_key?: string
  polymorphic?: boolean
  targets?: string[]
  conditions?: ({ column: string; equals?: string | null; not?: string | null } | string)[]
}

export interface RailsTable {
  model: string
  id_prefix: string | null
  columns: RailsColumn[]
  indexes: { columns: string[]; unique: boolean }[]
  associations: RailsAssociation[]
}

export type TableKey = keyof typeof relations

export const railsTables = facts as unknown as Record<string, RailsTable>

export const tableOf = (key: TableKey) => relations[key].table

export const tableKeys = Object.keys(relations) as TableKey[]

export const keyOf = (tableName: string) =>
  tableKeys.find((key) => getTableName(tableOf(key)) === tableName) as TableKey

export const camelize = (name: string) => name.replace(/_([a-z])/g, (_, char) => char.toUpperCase())

export const columnsOf = (key: TableKey) => getColumns(tableOf(key)) as Record<string, Column>

/** Rails associations whose name only makes sense in Ruby. */
const renamedAssociations: Record<string, string> = {
  'spree_product_translations.translated_model': 'product',
  'spree_variant_media.asset': 'media',
}

/**
 * The relations that stand for an association. A polymorphic one has a relation
 * for each covered table it can point at: `viewableProduct`.
 */
export function relationNames(tableName: string, { name, targets }: RailsAssociation): string[] {
  if (targets) {
    return targets.map((target) => camelize(`${name}_${railsTables[target]?.model}`))
  }
  return [renamedAssociations[`${tableName}.${name}`] ?? camelize(name)]
}
