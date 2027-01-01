import { ID_PREFIXES } from '@spree/core'
import { type Column, getTableName, is, type Relation, type SQL, Table } from 'drizzle-orm'
import { getTableConfig, PgDialect } from 'drizzle-orm/pg-core'
import { describe, expect, it } from 'vitest'
import { polymorphicPrefixes, typeNamesOf } from '../src/db/columns'
import { relations } from '../src/db/relations'
import * as schema from '../src/db/schema'
import { leftOut } from './left-out'
import {
  camelize,
  columnsOf,
  keyOf,
  type RailsAssociation,
  type RailsColumn,
  railsIdPrefixes,
  railsTables,
  relationNames,
  type TableKey,
  tableKeys,
  tableOf,
} from './rails'

// Compares the models with what Rails knows about the same tables. When this
// fails after a migration, update the model in src/db, or list the column in
// left-out.ts with the reason.

const SQL_TYPES: Record<string, string> = {
  varchar: 'string',
  numeric: 'decimal',
  timestamp: 'datetime',
  jsonb: 'json',
}

const columnNamed = (key: TableKey, name: string) =>
  Object.values(columnsOf(key)).find((column) => column.name === name) as Column

/** The condition of an index as the facts write it: `deleted_at is null`. */
const plainCondition = (condition: SQL) =>
  new PgDialect()
    .sqlToQuery(condition.inlineParams())
    .sql.replace(/"\w+"\.|[()"]/g, '')
    .replace(/'[^']*'|[^']+/g, (part) => (part.startsWith("'") ? part : part.toLowerCase()))

/** What a foreign key does on a delete or an update; Rails has no name for the default. */
const railsAction = (action = 'no action') =>
  action === 'no action' ? undefined : action === 'set null' ? 'nullify' : action

/** The settings Rails keeps encrypted elsewhere, of every type a record can have. */
const secretNames = (settings: object = {}): string[] =>
  Object.entries(settings).flatMap(([name, setting]) => {
    if (typeof setting !== 'object' || setting === null) return []
    return 'x-spree-secret' in setting ? [name] : secretNames(setting)
  })

function describeColumn(column: Column): RailsColumn {
  const sqlType = column.getSQLType().replace(/\(.*/, '')
  const facts: RailsColumn = {
    name: column.name,
    type: SQL_TYPES[sqlType] ?? sqlType,
    null: !column.notNull,
  }
  if (column.hasDefault) facts.default = column.mapToDriverValue(column.default)
  if (column.enumValues) facts.values = [...column.enumValues]
  if (sqlType === 'bigint' && column.columnType === 'PgCustomColumn') {
    facts.type = 'integer'
    const [encoded, prefix] = String(column.mapFromDriverValue(1)).split('_').reverse()
    expect(encoded).toHaveLength(10)
    const prefixes = polymorphicPrefixes(column)
    if (prefixes) facts.polymorphic = prefixes
    else if (column.name !== 'id') facts.references = prefix
  }
  if (column.columnType === 'PgCustomColumn' && sqlType === 'varchar') {
    facts.stores_class_name = true
  }
  return facts
}

/** A relation in the words of the Rails facts. */
function describeRelation(key: TableKey, name: string) {
  const relation = (relations[key].relations as Record<string, Relation>)[name]
  if (!relation) return undefined

  const columnName = (side: Relation['sourceColumns']) =>
    side.map(({ _: { tableName, key: field } }) => {
      const target = tableName as TableKey
      return `${getTableName(tableOf(target))}.${columnsOf(target)[field]?.name}`
    })

  return {
    many: relation.relationType === 'many',
    target: getTableName(tableOf(relation.targetTableName as TableKey)),
    from: columnName(relation.sourceColumns),
    to: columnName(relation.targetColumns),
    through: relation.through && [
      columnName(relation.through.source),
      columnName(relation.through.target),
    ],
    where: typeof relation.where === 'object' ? relation.where : {},
    onSource: relation.isFilterReversed ?? false,
  }
}

function expectedRelation(tableName: string, association: RailsAssociation) {
  const { target = '', foreign_key, primary_key = 'id', through, kind } = association
  const base = { many: kind === 'has_many', target, onSource: false }
  const where = Object.fromEntries(
    (association.conditions ?? []).map((condition) => {
      if (typeof condition === 'string') return [condition, 'has no relation filter']
      const value =
        condition.not === null
          ? { isNotNull: true }
          : condition.equals === null
            ? { isNull: true }
            : condition.equals
      return [camelize(condition.column), value]
    }),
  )

  if (through) {
    const associations = railsTables[tableName]?.associations ?? []
    const join = associations.find(({ name }) => name === through)
    const reverse = railsTables[join?.target ?? '']?.associations.find(
      (other) => other.kind === 'belongs_to' && other.target === target,
    )
    return {
      ...base,
      where,
      from: [`${tableName}.id`],
      to: [`${target}.id`],
      through: [
        [`${join?.target}.${join?.foreign_key}`],
        [`${join?.target}.${reverse?.foreign_key}`],
      ],
    }
  }

  const columns = (table: string, key: string | string[] = []) =>
    [key].flat().map((column) => `${table}.${column}`)
  return {
    ...base,
    where,
    through: undefined,
    from: columns(tableName, kind === 'belongs_to' ? foreign_key : primary_key),
    to: columns(target, kind === 'belongs_to' ? primary_key : foreign_key),
  }
}

it('covers the tables Rails lists', () => {
  expect(tableKeys.map((key) => getTableName(tableOf(key))).sort()).toEqual(
    Object.keys(railsTables).sort(),
  )
})

it('keeps the storage tables out of what it exports', () => {
  const tables = Object.values(schema).filter((entry) => is(entry, Table))
  expect(tables.map(getTableName).filter((name) => !name.startsWith('spree_'))).toEqual([])
})

it('has the id prefix Rails gives each model, and no others', () => {
  expect(ID_PREFIXES).toEqual(railsIdPrefixes)
})

describe.each(Object.entries(railsTables))('%s', (tableName, facts) => {
  const key = keyOf(tableName)
  const table = tableOf(key)
  const columnsLeftOut = leftOut[tableName] ?? {}

  it('has every column, with its type, nullability, default, id prefix and values', () => {
    const columns = Object.values(columnsOf(key))

    expect(columns.map(describeColumn).sort((a, b) => a.name.localeCompare(b.name))).toEqual(
      facts.columns
        .filter(({ name }) => !(name in columnsLeftOut))
        .map(({ class_names, enum: numbers, ...column }) => column)
        .sort((a, b) => a.name.localeCompare(b.name)),
    )
  })

  it('turns the class Rails stores into the short type name, and back', () => {
    for (const { name, class_names } of facts.columns) {
      if (!class_names || name in columnsLeftOut) continue
      const column = columnNamed(key, name)

      expect([...(typeNamesOf(column) ?? [])].sort()).toEqual(Object.keys(class_names))
      for (const [short, className] of Object.entries(class_names)) {
        expect(column.mapToDriverValue(short)).toBe(className)
        expect(column.mapFromDriverValue(className)).toBe(short)
      }
    }
  })

  it('turns the number Rails stores into its name, and back', () => {
    for (const { name, enum: numbers } of facts.columns) {
      if (!numbers || name in columnsLeftOut) continue
      const column = columnNamed(key, name)

      for (const [short, number] of Object.entries(numbers)) {
        expect(column.mapToDriverValue(short)).toBe(number)
        expect(column.mapFromDriverValue(number)).toBe(short)
      }
    }
  })

  it.runIf(facts.preferences && !('preferences' in columnsLeftOut))(
    'has a schema for its settings, and never returns a secret one',
    () => {
      expect(schema).toHaveProperty(`${camelize(facts.model)}Preferences`)

      const secrets = secretNames(facts.preferences)
      const stored = Object.fromEntries(secrets.map((name) => [name, 'sample']))
      expect(columnNamed(key, 'preferences').mapFromDriverValue(stored)).toEqual({})
    },
  )

  it.runIf(facts.id_prefix)('reads its id with the prefix the API uses', () => {
    const { id } = columnsOf(key)
    expect(id?.mapFromDriverValue(1)).toMatch(new RegExp(`^${facts.id_prefix}_`))
  })

  it('has the indexes on the columns it covers', () => {
    const inModel = getTableConfig(table).indexes.map(({ config }) => ({
      columns: config.columns.map((column) => (column as Column).name),
      unique: config.unique ?? false,
      where: config.where && plainCondition(config.where),
    }))
    const inRails = facts.indexes.filter(({ columns }) =>
      columns.every((column) => !(column in columnsLeftOut)),
    )
    // One column can have a unique index and another one that is not.
    type Index = { columns: string[]; unique: boolean }
    const inOrder = (a: Index, b: Index) =>
      a.columns.join().localeCompare(b.columns.join()) || Number(a.unique) - Number(b.unique)

    expect(inModel.sort(inOrder)).toEqual(inRails.sort(inOrder))
  })

  it('has the foreign keys the database enforces, and no others', () => {
    const inModel = getTableConfig(table).foreignKeys.map((foreignKey) => {
      const { columns, foreignTable, foreignColumns } = foreignKey.reference()
      return {
        columns: columns.map(({ name }) => name),
        references: {
          table: getTableName(foreignTable),
          columns: foreignColumns.map(({ name }) => name),
        },
        on_delete: railsAction(foreignKey.onDelete),
        on_update: railsAction(foreignKey.onUpdate),
      }
    })
    const byColumns = (a: { columns: string[] }, b: { columns: string[] }) =>
      a.columns.join().localeCompare(b.columns.join())

    expect(inModel.sort(byColumns)).toEqual([...facts.foreign_keys].sort(byColumns))
  })

  it('has the relations Rails declares, and no others', () => {
    const expected: Record<string, unknown> = {}
    for (const association of facts.associations) {
      const names = relationNames(tableName, association)
      if (names.length === 0) continue

      for (const [index, target] of (association.targets ?? []).entries()) {
        expected[names[index] as string] = {
          many: false,
          target,
          from: [`${tableName}.${association.name}_id`],
          to: [`${target}.id`],
          through: undefined,
          where: { [camelize(`${association.name}_type`)]: railsTables[target]?.model },
          onSource: true,
        }
      }
      if (association.polymorphic) continue

      expected[names[0] as string] = expectedRelation(tableName, association)
    }

    const names = Object.keys(relations[key].relations).filter((name) => name !== 'files')
    expect(Object.fromEntries(names.map((name) => [name, describeRelation(key, name)]))).toEqual(
      expected,
    )
  })

  it('has the files Rails attaches', () => {
    const slots: Record<string, string> =
      (schema.FILE_SLOTS as Record<string, Record<string, string>>)[facts.model] ?? {}
    const files = Object.entries(facts.files ?? {})

    expect(Object.keys(slots).sort()).toEqual(files.map(([slot]) => slot))
    expect('files' in relations[key].relations).toBe(files.length > 0)
    for (const [slot, { private_document }] of files) {
      if (private_document) expect(slots[slot]).toBe('private')
    }
  })

  it('leaves out only what exists', () => {
    const columns = facts.columns.map(({ name }) => name)
    expect(columns).toEqual(expect.arrayContaining(Object.keys(columnsLeftOut)))
  })
})
