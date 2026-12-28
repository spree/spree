import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps } from '../columns'

/** A product's text in one language; `products` holds the store's default language. */
export const productTranslations = snakeCase.table(
  'spree_product_translations',
  {
    productId: prefixedId('prod', 'spree_product_id').notNull(),
    locale: varchar().notNull(),
    name: varchar(),
    slug: varchar(),
    description: text(),
    metaTitle: varchar(),
    metaDescription: text(),
    metaKeywords: varchar(),
    ...timestamps,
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
