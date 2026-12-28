import { type EmptyRelations, getTableName } from 'drizzle-orm'
import { drizzle, type NodePgDatabase } from 'drizzle-orm/node-postgres'
import { Pool, type PoolConfig } from 'pg'
import { createDecrypt, parseEnvelope } from './encryption'
import {
  type AnyRelationsPart,
  type MergedRelations,
  mergeRelations,
  type Tables,
} from './merge-relations'

const READ_ONLY = '-c default_transaction_read_only=on'

export interface ReadOnlyDbOptions<Schema extends Tables, Parts extends AnyRelationsPart[]> {
  /** The project's own tables. */
  schema?: Schema
  /** The relations a project and its extensions add, each from `defineRelationsPart`. */
  relations?: [...Parts]
  /** Connections in the pool; 2 by default. */
  max?: number
}

/** Drizzle's database without the methods that write. */
export type ReadOnlyDb<
  Schema extends Tables = EmptyRelations,
  Parts extends AnyRelationsPart[] = [],
> = Omit<
  NodePgDatabase<MergedRelations<Schema, Parts>>,
  'insert' | 'update' | 'delete' | 'refreshMaterializedView'
> & { $client: Pool }

/** The database Rails uses, from the same environment variables. */
export function connectionConfig(env: NodeJS.ProcessEnv = process.env): PoolConfig {
  if (env.DATABASE_URL) {
    const url = new URL(env.DATABASE_URL)
    // In the URL, because its own `options` would replace ours; the last one wins.
    const options = [url.searchParams.get('options'), READ_ONLY].filter(Boolean).join(' ')
    url.searchParams.set('options', options)
    return { connectionString: url.toString() }
  }

  return {
    host: env.DATABASE_HOST || 'localhost',
    port: Number(env.DATABASE_PORT || 5432),
    user: env.DATABASE_USERNAME || 'postgres',
    database: env.DATABASE_NAME || 'spree_development',
    options: READ_ONLY,
  }
}

/**
 * Opens a read-only connection to Spree's database. A script closes it with
 * `await db.$client.end()` when it is done.
 */
export function createReadOnlyDb<
  Schema extends Tables = EmptyRelations,
  Parts extends AnyRelationsPart[] = [],
>({
  schema,
  relations,
  max = 2,
}: ReadOnlyDbOptions<Schema, Parts> = {}): ReadOnlyDb<Schema, Parts> {
  const db = drizzle({
    client: new Pool({ ...connectionConfig(), max }),
    relations: mergeRelations(schema, relations),
  })
  decryptStrings(db as unknown as NodePgDatabase)
  return db
}

/**
 * Decrypts what Rails encrypted, in any `varchar` or `text` column. Drizzle's
 * codecs convert every value a query returns, but a codec does not know its
 * column, so this wraps the lookup, which does, to name it in the warning.
 */
function decryptStrings(db: NodePgDatabase): void {
  // Drizzle's types mark the dialect as internal.
  const { codecs } = (db as unknown as { dialect: { codecs: CodecLookup } }).dialect
  const decrypt = createDecrypt()
  const warned = new Set<string>()
  const lookup = codecs.get.bind(codecs)

  codecs.get = (column, type, override) => {
    const codec = lookup(column, type, override)
    const isString = column.codec === 'varchar' || column.codec === 'text'
    const isRead = type === 'normalize' || type === 'normalizeInJson'
    if (!isString || !isRead || column.dimensions) return codec

    return (value: unknown) => {
      const envelope = typeof value === 'string' ? parseEnvelope(value) : undefined
      if (!envelope) return value

      const plain = decrypt(envelope)
      const name = `${getTableName(column.table)}.${column.name}`
      if (plain === null && !warned.has(name)) {
        warned.add(name)
        console.warn(
          `[@spree/server] ${name} holds a value that could not be decrypted, so it reads as null. Check the ACTIVE_RECORD_ENCRYPTION_* variables.`,
        )
      }
      return plain
    }
  }
}

interface CodecLookup {
  get(
    column: {
      codec?: string
      dimensions?: number
      name: string
      table: Parameters<typeof getTableName>[0]
    },
    type: string,
    override?: string,
  ): ((value: unknown) => unknown) | undefined
}
