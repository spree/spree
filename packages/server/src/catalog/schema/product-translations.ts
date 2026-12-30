import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, translationColumns } from '../../db/columns'
import { products } from './products'

/** A product's text in one language; `products` holds the store's default language. */
export const productTranslations = snakeCase.table(
  'spree_product_translations',
  {
    productId: prefixedId(ID_PREFIXES.product, 'spree_product_id')
      .notNull()
      .references(() => products.id),
    name: varchar(),
    slug: varchar(),
    description: text(),
    metaTitle: varchar(),
    metaDescription: text(),
    ...translationColumns,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.locale),
    uniqueIndex().on(t.locale, t.slug),
    uniqueIndex().on(t.productId, t.locale),
  ],
)

export type ProductTranslation = typeof productTranslations.$inferSelect
