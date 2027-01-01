import { ID_PREFIXES } from '@spree/core'
import { sql } from 'drizzle-orm'
import { boolean, index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps } from '../../db/columns'

export const taxCategories = snakeCase.table(
  'spree_tax_categories',
  {
    id: prefixedId(ID_PREFIXES.tax_category).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    description: varchar(),
    isDefault: boolean().default(false),
    taxCode: varchar(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.isDefault),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name).where(sql`${t.deletedAt} is null`),
  ],
)

export type TaxCategory = typeof taxCategories.$inferSelect
export type TaxCategoryId = TaxCategory['id']
