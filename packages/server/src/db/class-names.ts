import type { Column } from 'drizzle-orm'
import type { NodePgDatabase } from 'drizzle-orm/node-postgres'
import { isTypeName } from './columns'

type Codec = ((value: unknown, ...rest: unknown[]) => unknown) | undefined
interface Codecs {
  get(column: Column, type: string, override?: string): Codec
  codecsOf(column: Column, override?: string): { normalizeParam?: Codec }
}

/**
 * Reads and filters `className` in type columns as if it were `spreeClass`, so the
 * API's name (`customer`) works with the class an app put in its place. It belongs
 * to the connection, because every connection shares the tables.
 */
export function replaceClassName(db: NodePgDatabase, spreeClass: string, className: string): void {
  // Drizzle's types mark the dialect as internal.
  const { dialect } = db as unknown as {
    dialect: { codecs: Codecs; escapeString(value: string): string }
  }
  const { codecs } = dialect
  const get = codecs.get.bind(codecs)
  const codecsOf = codecs.codecsOf.bind(codecs)

  codecs.get = (column, type, override) => {
    const codec = get(column, type, override)
    const isRead = type === 'normalize' || type === 'normalizeInJson'
    if (!isRead || !isTypeName(column)) return codec

    return (value, ...rest) => {
      const stored = codec ? codec(value, ...rest) : value
      return stored === className ? spreeClass : stored
    }
  }

  // Drizzle looks up a column's codecs just before it writes the column's value.
  let isTypeValue = false

  codecs.codecsOf = (column, override) => {
    const all = codecsOf(column, override)
    isTypeValue = isTypeName(column)
    if (!isTypeValue) return all

    const normalizeParam: Codec = (value, ...rest) => {
      isTypeValue = false
      const wanted = value === spreeClass ? className : value
      return all.normalizeParam ? all.normalizeParam(wanted, ...rest) : wanted
    }
    return { ...all, normalizeParam }
  }

  // `inlineParams()` skips the codecs and writes the value into the SQL.
  const escapeString = dialect.escapeString.bind(dialect)
  dialect.escapeString = (value) => {
    const isReplaced = isTypeValue && value === spreeClass
    isTypeValue = false
    return escapeString(isReplaced ? className : value)
  }
}
