import { ID_PREFIXES } from '@spree/core'
import {
  bigint,
  boolean,
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps, translationColumns } from '../../db/columns'

export const categories = snakeCase.table(
  'spree_categories',
  {
    id: prefixedId(ID_PREFIXES.category).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar().notNull(),
    parentId: prefixedId(ID_PREFIXES.category),
    position: integer().default(0),
    /** With its ancestors: `clothing/shirts`. */
    permalink: varchar(),
    /**
     * The tree as a nested set: a category's descendants have an `lft` between its
     * `lft` and `rgt`.
     */
    lft: bigint({ mode: 'number' }),
    rgt: bigint({ mode: 'number' }),
    description: text(),
    metaTitle: varchar(),
    metaDescription: varchar(),
    metaKeywords: varchar(),
    depth: integer(),
    /** With its ancestors: `Clothing -> Shirts`. */
    prettyName: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.lft),
    index().on(t.name),
    index().on(t.parentId),
    index().on(t.permalink),
    uniqueIndex().on(t.permalink, t.storeId),
    index().on(t.position),
    index().on(t.prettyName),
    index().on(t.rgt),
    index().on(t.storeId),
  ],
)

export type Category = typeof categories.$inferSelect
export type CategoryId = Category['id']

/** The text of a category in one language. */
export const categoryTranslations = snakeCase.table(
  'spree_category_translations',
  {
    name: varchar(),
    categoryId: prefixedId(ID_PREFIXES.category, 'spree_category_id')
      .notNull()
      .references(() => categories.id),
    description: text(),
    metaTitle: varchar(),
    metaDescription: varchar(),
    metaKeywords: varchar(),
    permalink: varchar(),
    prettyName: varchar(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), index().on(t.prettyName), uniqueIndex().on(t.categoryId, t.locale)],
)

export type CategoryTranslation = typeof categoryTranslations.$inferSelect

/** Shows a category on a sales channel. */
export const categoryPublications = snakeCase.table(
  'spree_category_publications',
  {
    id: prefixedId(ID_PREFIXES.category_publication).primaryKey(),
    categoryId: prefixedId(ID_PREFIXES.category).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    announced: boolean().notNull().default(false),
    publishedAt: timestamp(),
    unpublishedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.announced, t.unpublishedAt, t.publishedAt),
    uniqueIndex().on(t.categoryId, t.channelId),
    index().on(t.channelId),
  ],
)

export type CategoryPublication = typeof categoryPublications.$inferSelect
export type CategoryPublicationId = CategoryPublication['id']

export const productCategories = snakeCase.table(
  'spree_product_categories',
  {
    id: prefixedId(ID_PREFIXES.product_category).primaryKey(),
    productId: prefixedId(ID_PREFIXES.product),
    categoryId: prefixedId(ID_PREFIXES.category),
    position: integer(),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.categoryId),
    index().on(t.position),
    index().on(t.productId),
    uniqueIndex().on(t.productId, t.categoryId),
  ],
)

export type ProductCategory = typeof productCategories.$inferSelect
export type ProductCategoryId = ProductCategory['id']
