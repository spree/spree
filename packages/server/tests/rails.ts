import { type Column, getColumns, getTableName } from 'drizzle-orm'
import facts from '../schemas/rails.json'
import { relations } from '../src/db/relations'
import { relationsLeftOut } from './left-out'

// What Rails knows about the covered tables, and how its names map to the models.

export interface RailsColumn {
  name: string
  type: string
  null: boolean
  references?: string
  /** The types a polymorphic key can point at, with the id prefix of each. */
  polymorphic?: Record<string, string>
  stores_class_name?: boolean
  /** The classes a short name does not lead back to by adding `Spree::`. */
  class_names?: Record<string, string>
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
  /** `where` is the condition of an index that covers only some rows. */
  indexes: { columns: string[]; unique: boolean; where?: string }[]
  /** The constraints the database enforces; most ids have none. */
  foreign_keys: {
    columns: string[]
    references: { table: string; columns: string[] }
    on_delete?: string
    on_update?: string
  }[]
  associations: RailsAssociation[]
  /** The places a file can have on the record. */
  files?: Record<string, { private_document: boolean }>
}

/** `files` is a query, not a table. */
export type TableKey = Exclude<keyof typeof relations, 'files'>

const { id_prefixes, ...tables } = facts

/** The id prefix of every model in Rails, not only the covered ones. */
export const railsIdPrefixes: Record<string, string> = id_prefixes

export const railsTables = tables as unknown as Record<string, RailsTable>

export const tableOf = (key: TableKey) => relations[key].table

export const tableKeys = Object.keys(relations).filter((key) => key !== 'files') as TableKey[]

export const keyOf = (tableName: string) =>
  tableKeys.find((key) => getTableName(tableOf(key)) === tableName) as TableKey

export const camelize = (name: string) => name.replace(/_([a-z])/g, (_, char) => char.toUpperCase())

export const columnsOf = (key: TableKey) => getColumns(tableOf(key)) as Record<string, Column>

/** Rails associations whose name only makes sense in Ruby. */
const renamedAssociations: Record<string, string> = {
  'spree_custom_field_choice_translations.translated_model': 'customFieldChoice',
  'spree_custom_field_definition_translations.translated_model': 'customFieldDefinition',
  'spree_custom_field_translations.translated_model': 'customField',
  'spree_product_translations.translated_model': 'product',
  'spree_variant_media.asset': 'media',
}

/**
 * The relations that stand for an association. A polymorphic one has a relation
 * for each covered table it can point at: `viewableProduct`. One left out has none.
 */
export function relationNames(tableName: string, { name, targets }: RailsAssociation): string[] {
  if (name in relationsLeftOut || `${tableName}.${name}` in relationsLeftOut) return []
  if (targets) {
    return targets.map((target) => camelize(`${name}_${railsTables[target]?.model}`))
  }
  return [renamedAssociations[`${tableName}.${name}`] ?? camelize(name)]
}
