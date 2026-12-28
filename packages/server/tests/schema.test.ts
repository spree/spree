import { type Column, getColumns, getTableName, type Relation } from 'drizzle-orm'
import { getTableConfig } from 'drizzle-orm/pg-core'
import { describe, expect, it } from 'vitest'
import rails from '../schemas/rails.json'
import { relations } from '../src/db/relations'
import { schema } from '../src/db/schema'
import { leftOut, renamedAssociations } from './left-out'

// Compares the models with what Rails knows about the same tables. When this
// fails after a migration, update the model in src/db, or list the column or the
// association in left-out.ts with the reason.

interface RailsColumn {
  name: string
  type: string
  null: boolean
  references?: string
  polymorphic?: boolean
  stores_class_name?: boolean
  values?: string[]
}

interface RailsAssociation {
  name: string
  kind?: 'belongs_to' | 'has_one' | 'has_many'
  target?: string
  through?: string
  foreign_key?: string
  polymorphic?: boolean
  targets?: string[]
  conditions?: ({ column: string; equals?: string | null; not?: string | null } | string)[]
}

interface RailsTable {
  model: string
  id_prefix: string | null
  columns: RailsColumn[]
  indexes: { columns: string[]; unique: boolean }[]
  associations: RailsAssociation[]
}

type TableKey = keyof typeof schema

const railsTables = rails as unknown as Record<string, RailsTable>
const tableKeys = Object.keys(schema) as TableKey[]
const keyOf = (tableName: string) =>
  tableKeys.find((key) => getTableName(schema[key]) === tableName) as TableKey
const camelize = (name: string) => name.replace(/_([a-z])/g, (_, char) => char.toUpperCase())

const SQL_TYPES: Record<string, string> = {
  bigint: 'integer',
  varchar: 'string',
  numeric: 'decimal',
  timestamp: 'datetime',
  jsonb: 'json',
}

function describeColumn(column: Column): RailsColumn {
  const sqlType = column.getSQLType().replace(/\(.*/, '')
  const facts: RailsColumn = {
    name: column.name,
    type: SQL_TYPES[sqlType] ?? sqlType,
    null: !column.notNull,
  }
  if (column.enumValues) facts.values = [...column.enumValues]
  if (sqlType === 'bigint') {
    const [encoded, prefix] = String(column.mapFromDriverValue(1)).split('_').reverse()
    expect(encoded).toHaveLength(10)
    if (!prefix) facts.polymorphic = true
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
      const columns = getColumns(schema[tableName as TableKey]) as Record<string, Column>
      return `${getTableName(schema[tableName as TableKey])}.${columns[field]?.name}`
    })

  return {
    many: relation.relationType === 'many',
    target: getTableName(schema[relation.targetTableName as TableKey]),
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
  const { target = '', foreign_key, through, kind } = association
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

  return {
    ...base,
    where,
    through: undefined,
    from: [kind === 'belongs_to' ? `${tableName}.${foreign_key}` : `${tableName}.id`],
    to: [kind === 'belongs_to' ? `${target}.id` : `${target}.${foreign_key}`],
  }
}

it('covers the tables Rails lists', () => {
  expect(tableKeys.map((key) => getTableName(schema[key])).sort()).toEqual(
    Object.keys(railsTables).sort(),
  )
})

describe.each(Object.entries(railsTables))('%s', (tableName, facts) => {
  const key = keyOf(tableName)
  const table = schema[key]
  const columnsLeftOut = leftOut[tableName]?.columns ?? {}
  const associationsLeftOut = leftOut[tableName]?.associations ?? {}

  it('has every column, with its type, nullability, id prefix and values', () => {
    const columns = Object.values(getColumns(table) as Record<string, Column>)

    expect(columns.map(describeColumn).sort((a, b) => a.name.localeCompare(b.name))).toEqual(
      facts.columns
        .filter(({ name }) => !(name in columnsLeftOut))
        .sort((a, b) => a.name.localeCompare(b.name)),
    )
  })

  it.runIf(facts.id_prefix)('reads its id with the prefix the API uses', () => {
    const { id } = getColumns(table) as Record<string, Column>
    expect(id?.mapFromDriverValue(1)).toMatch(new RegExp(`^${facts.id_prefix}_`))
  })

  it('has the indexes on the columns it covers', () => {
    const inModel = getTableConfig(table).indexes.map(({ config }) => ({
      columns: config.columns.map((column) => (column as Column).name),
      unique: config.unique ?? false,
    }))
    const inRails = facts.indexes.filter(({ columns }) =>
      columns.every((column) => !(column in columnsLeftOut)),
    )
    const byColumns = (a: { columns: string[] }, b: { columns: string[] }) =>
      a.columns.join().localeCompare(b.columns.join())

    expect(inModel.sort(byColumns)).toEqual(inRails.sort(byColumns))
  })

  it('has the relations Rails declares, and no others', () => {
    const expected: Record<string, unknown> = {}
    for (const association of facts.associations) {
      if (association.name in associationsLeftOut) continue

      for (const target of association.targets ?? []) {
        const { model } = railsTables[target] as RailsTable
        expected[`${camelize(association.name)}${camelize(`_${model}`)}`] = {
          many: false,
          target,
          from: [`${tableName}.${association.name}_id`],
          to: [`${target}.id`],
          through: undefined,
          where: { [camelize(`${association.name}_type`)]: model },
          onSource: true,
        }
      }
      if (association.polymorphic) continue

      const name = renamedAssociations[`${tableName}.${association.name}`]
      expected[name ?? camelize(association.name)] = expectedRelation(tableName, association)
    }

    const names = Object.keys(relations[key].relations)
    expect(Object.fromEntries(names.map((name) => [name, describeRelation(key, name)]))).toEqual(
      expected,
    )
  })

  it('leaves out only what exists', () => {
    const columns = facts.columns.map(({ name }) => name)
    const associations = facts.associations.map(({ name }) => name)

    expect(columns).toEqual(expect.arrayContaining(Object.keys(columnsLeftOut)))
    expect(associations).toEqual(expect.arrayContaining(Object.keys(associationsLeftOut)))
  })
})
