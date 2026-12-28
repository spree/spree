import {
  COLLECTION_MEMBERSHIP_SOURCES,
  COLLECTION_SORT_ORDERS,
  ID_PREFIXES,
  MATCH_POLICIES,
} from '@spree/core'
import {
  boolean,
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import {
  metadata,
  preferences,
  prefixedId,
  timestamps,
  translationColumns,
  typeName,
} from '../../db/columns'

export const collections = snakeCase.table(
  'spree_collections',
  {
    id: prefixedId(ID_PREFIXES.collection).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    permalink: varchar(),
    automatic: boolean().notNull(),
    rulesMatchPolicy: varchar({ enum: MATCH_POLICIES }).notNull(),
    sortOrder: varchar({ enum: COLLECTION_SORT_ORDERS }).notNull(),
    position: integer(),
    metaTitle: varchar(),
    metaDescription: varchar(),
    metaKeywords: varchar(),
    description: text(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.permalink)],
)

export type Collection = typeof collections.$inferSelect
export type CollectionId = Collection['id']

/** The text of a collection in one language. */
export const collectionTranslations = snakeCase.table(
  'spree_collection_translations',
  {
    name: varchar(),
    collectionId: prefixedId(ID_PREFIXES.collection, 'spree_collection_id').notNull(),
    permalink: varchar(),
    metaTitle: varchar(),
    metaDescription: varchar(),
    metaKeywords: varchar(),
    description: text(),
    ...translationColumns,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.collectionId, t.locale)],
)

export type CollectionTranslation = typeof collectionTranslations.$inferSelect

/** Shows a collection on a sales channel. */
export const collectionPublications = snakeCase.table(
  'spree_collection_publications',
  {
    id: prefixedId(ID_PREFIXES.collection_publication).primaryKey(),
    collectionId: prefixedId(ID_PREFIXES.collection).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    announced: boolean().notNull(),
    publishedAt: timestamp(),
    unpublishedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.announced, t.unpublishedAt, t.publishedAt),
    index().on(t.channelId),
    uniqueIndex().on(t.collectionId, t.channelId),
  ],
)

export type CollectionPublication = typeof collectionPublications.$inferSelect
export type CollectionPublicationId = CollectionPublication['id']

const COLLECTION_RULE_CLASSES = {
  available_on: 'Spree::CollectionRules::AvailableOn',
  category: 'Spree::CollectionRules::Category',
  custom_field: 'Spree::CollectionRules::CustomField',
  in_stock: 'Spree::CollectionRules::InStock',
  price: 'Spree::CollectionRules::Price',
  product_type: 'Spree::CollectionRules::ProductType',
  sale: 'Spree::CollectionRules::Sale',
  seller: 'Spree::CollectionRules::Seller',
  tag: 'Spree::CollectionRules::Tag',
  title: 'Spree::CollectionRules::Title',
}

/** A condition a product meets to be in an automatic collection. */
export const collectionRules = snakeCase.table(
  'spree_collection_rules',
  {
    id: prefixedId(ID_PREFIXES.collection_rule).primaryKey(),
    type: typeName(COLLECTION_RULE_CLASSES).notNull(),
    collectionId: prefixedId(ID_PREFIXES.collection).notNull(),
    value: varchar(),
    matchPolicy: varchar().notNull(),
    preferences: preferences(),
    ...timestamps,
  },
  (t) => [index().on(t.collectionId), index().on(t.collectionId, t.type)],
)

export type CollectionRule = typeof collectionRules.$inferSelect
export type CollectionRuleId = CollectionRule['id']

/** A product kept out of an automatic collection. */
export const collectionExclusions = snakeCase.table(
  'spree_collection_exclusions',
  {
    id: prefixedId(ID_PREFIXES.collection_exclusion).primaryKey(),
    collectionId: prefixedId(ID_PREFIXES.collection).notNull(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.collectionId, t.productId), index().on(t.productId)],
)

export type CollectionExclusion = typeof collectionExclusions.$inferSelect
export type CollectionExclusionId = CollectionExclusion['id']

export const productCollections = snakeCase.table(
  'spree_product_collections',
  {
    id: prefixedId(ID_PREFIXES.product_collection).primaryKey(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    collectionId: prefixedId(ID_PREFIXES.collection).notNull(),
    position: integer(),
    source: varchar({ enum: COLLECTION_MEMBERSHIP_SOURCES }),
    ...timestamps,
  },
  (t) => [
    index().on(t.collectionId),
    uniqueIndex().on(t.collectionId, t.productId),
    index().on(t.productId),
  ],
)

export type ProductCollection = typeof productCollections.$inferSelect
export type ProductCollectionId = ProductCollection['id']
