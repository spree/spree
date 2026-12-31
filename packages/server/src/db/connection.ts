import { type AnyRelations, type EmptyRelations, getTableName } from 'drizzle-orm'
import { drizzle, type NodePgDatabase } from 'drizzle-orm/node-postgres'
import { Pool, type PoolClient, type PoolConfig } from 'pg'
import type { customers as spreeCustomers } from '../customers/schema'
import type { adminUsers as spreeAdminUsers } from '../staff/schema'
import { replaceClassName } from './class-names'
import { createDecrypt, parseEnvelope } from './encryption'
import {
  type AnyRelationsPart,
  type MergedRelations,
  mergeRelations,
  type Tables,
} from './merge-relations'
import { prefixPolymorphicIds } from './polymorphic-ids'
import { readPreferences } from './preferences'
import { relationsBetween } from './relations'
import type { AdminUsersTable, CustomersTable, ReplacedTable } from './replaced-tables'
import * as spreeSchema from './schema'

type SpreeCustomers = typeof spreeCustomers
type SpreeAdminUsers = typeof spreeAdminUsers

const READ_ONLY = '-c default_transaction_read_only=on'

export interface ReadOnlyDbOptions<
  Schema extends Tables,
  Parts extends AnyRelationsPart[],
  Customers extends CustomersTable = SpreeCustomers,
  AdminUsers extends AdminUsersTable = SpreeAdminUsers,
> {
  /** The project's own tables. */
  schema?: Schema
  /** The relations a project and its extensions add, each from `defineRelationsPart`. */
  relations?: [...Parts]
  /** The app's own customers, when it replaced `Spree.customer_class`. */
  customers?: ReplacedTable<Customers>
  /** The app's own staff accounts, when it replaced `Spree.admin_user_class`. */
  adminUsers?: ReplacedTable<AdminUsers>
  /** Connections in the pool; 2 by default. */
  max?: number
}

type Writes = 'insert' | 'update' | 'delete' | 'refreshMaterializedView'

/** What `ReadOnlyDb` and its transactions share: Drizzle's database without the methods that write. */
type Reads<Relations extends AnyRelations> = Omit<
  NodePgDatabase<Relations>,
  Writes | 'transaction' | 'with'
> & {
  with(
    ...queries: Parameters<NodePgDatabase['with']>
  ): Omit<ReturnType<NodePgDatabase['with']>, Writes>
  /** Runs queries on one connection. It is always read-only. */
  transaction<Result>(
    run: (tx: Reads<Relations>) => Promise<Result>,
    config?: Omit<NonNullable<Parameters<NodePgDatabase['transaction']>[1]>, 'accessMode'>,
  ): Promise<Result>
}

export type ReadOnlyDb<
  Schema extends Tables = EmptyRelations,
  Parts extends AnyRelationsPart[] = [],
  Customers extends CustomersTable = SpreeCustomers,
  AdminUsers extends AdminUsersTable = SpreeAdminUsers,
> = Reads<MergedRelations<Schema, Parts, Customers, AdminUsers>> & { $client: Pool }

/** The database Rails uses, from the same environment variables. */
export function connectionConfig(env: NodeJS.ProcessEnv = process.env): PoolConfig {
  if (env.DATABASE_URL) {
    const url = parseUrl(env.DATABASE_URL)
    // In the URL, because its own `options` would replace ours; the last one wins.
    const options = [url.searchParams.get('options'), READ_ONLY].filter(Boolean).join(' ')
    url.searchParams.set('options', options)
    // libpq's name for the usual certificate authorities, with which it accepts only
    // `verify-full`. pg would open a file of that name; Node.js trusts them already.
    if (url.searchParams.get('sslrootcert') === 'system') {
      url.searchParams.delete('sslrootcert')
      url.searchParams.set('sslmode', 'verify-full')
    }
    // Rails tries this mode without encryption first; pg would insist on encryption.
    if (url.searchParams.get('sslmode') === 'allow') url.searchParams.delete('sslmode')
    // Without this, pg checks the certificate and its host name in these modes. Rails
    // checks neither, or with `verify-ca` only the certificate. pg refuses
    // `verify-ca` with this setting when the URL names no root certificate.
    const sslmode = url.searchParams.get('sslmode') ?? ''
    const isLessStrict =
      ['require', 'prefer'].includes(sslmode) ||
      (sslmode === 'verify-ca' && url.searchParams.has('sslrootcert'))
    if (isLessStrict && !url.searchParams.has('uselibpqcompat')) {
      url.searchParams.set('uselibpqcompat', 'true')
    }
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

function parseUrl(value: string): URL {
  try {
    return new URL(value)
  } catch {
    // The original error holds the URL, password included.
    throw new Error(
      'DATABASE_URL is not a valid URL. Percent-encode special characters in its password.',
    )
  }
}

/**
 * A connection pooler such as PgBouncer can drop the read-only setting without an
 * error. Setting it again with a query would change the pooler's connection for
 * its other clients, Rails among them, so the connection is refused instead.
 */
function refuseWritable(client: PoolClient, done: (error?: Error) => void): void {
  // The pool does not listen to a client it is still checking, and Node.js exits on
  // an error event without a listener. The query below fails with the same error.
  const ignore = () => {}
  client.on('error', ignore)
  const finish = (error?: Error) => {
    if (!error) client.off('error', ignore)
    done(error)
  }

  client.query('show default_transaction_read_only').then(({ rows }) => {
    const isReadOnly = rows[0]?.default_transaction_read_only === 'on'
    finish(
      isReadOnly
        ? undefined
        : new Error('The database connection is not read-only. Connect to PostgreSQL directly.'),
    )
  }, finish)
}

/**
 * Opens a read-only connection to Spree's database. A script closes it with
 * `await db.$client.end()` when it is done.
 */
export function createReadOnlyDb<
  Schema extends Tables = EmptyRelations,
  Parts extends AnyRelationsPart[] = [],
  Customers extends CustomersTable = SpreeCustomers,
  AdminUsers extends AdminUsersTable = SpreeAdminUsers,
>({
  schema,
  relations,
  customers,
  adminUsers,
  max = 2,
}: ReadOnlyDbOptions<Schema, Parts, Customers, AdminUsers> = {}): ReadOnlyDb<
  Schema,
  Parts,
  Customers,
  AdminUsers
> {
  const client = new Pool({ ...connectionConfig(), max, verify: refuseWritable })
  // The pool replaces a lost connection; without a listener Node.js would exit.
  client.on('error', ({ message }) => {
    console.warn(`[@spree/server] Lost an idle database connection: ${message}`)
  })

  const tables = {
    ...spreeSchema,
    ...(customers && { customers: customers.table }),
    ...(adminUsers && { adminUsers: adminUsers.table }),
  } as unknown as typeof spreeSchema
  const merged = mergeRelations(
    schema,
    relations,
    customers || adminUsers ? relationsBetween(tables) : undefined,
  )
  const db = drizzle({ client, relations: merged })
  // Customers first, as in Rails: a class that is both reads as `customer`.
  if (customers) {
    replaceClassName(db as unknown as NodePgDatabase, 'Spree::Customer', customers.className)
  }
  if (adminUsers) {
    replaceClassName(db as unknown as NodePgDatabase, 'Spree::AdminUser', adminUsers.className)
  }
  decryptStrings(db as unknown as NodePgDatabase)
  prefixPolymorphicIds(db as unknown as NodePgDatabase)
  readPreferences(db as unknown as NodePgDatabase)

  const transaction = db.transaction.bind(db)
  db.transaction = (run, config) => transaction(run, { ...config, accessMode: 'read only' })
  return db as unknown as ReadOnlyDb<Schema, Parts, Customers, AdminUsers>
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
