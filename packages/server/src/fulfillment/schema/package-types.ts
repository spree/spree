import { ID_PREFIXES, PACKAGE_TYPE_KINDS } from '@spree/core'
import { sql } from 'drizzle-orm'
import { boolean, index, numeric, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

export const packageTypes = snakeCase.table(
  'spree_package_types',
  {
    id: prefixedId(ID_PREFIXES.package_type).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    kind: varchar({ enum: PACKAGE_TYPE_KINDS }).notNull(),
    sellerId: prefixedId(ID_PREFIXES.seller),
    length: numeric({ precision: 8, scale: 2 }),
    width: numeric({ precision: 8, scale: 2 }),
    height: numeric({ precision: 8, scale: 2 }),
    dimensionsUnit: varchar({ enum: ['mm', 'cm', 'in', 'ft'] }),
    weight: numeric({ precision: 10, scale: 2 }),
    maxWeight: numeric({ precision: 10, scale: 2 }),
    weightUnit: varchar({ enum: ['g', 'kg', 'lb', 'oz'] }),
    default: boolean().notNull().default(false),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.sellerId),
    uniqueIndex().on(t.storeId).where(sql`${t.default} = true and ${t.sellerId} is null`),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name).where(sql`${t.sellerId} is null`),
    uniqueIndex()
      .on(t.storeId, t.sellerId)
      .where(sql`${t.default} = true and ${t.sellerId} is not null`),
    uniqueIndex().on(t.storeId, t.sellerId, t.name).where(sql`${t.sellerId} is not null`),
  ],
)

export type PackageType = typeof packageTypes.$inferSelect
export type PackageTypeId = PackageType['id']
