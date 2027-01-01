import { ID_PREFIXES, PRODUCT_STATUSES, type ProductStatus } from '@spree/core'
import { sql } from 'drizzle-orm'
import {
  boolean,
  index,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, prefixedId, softDelete, timestamps } from '../../db/columns'

export const products = snakeCase.table(
  'spree_products',
  {
    id: prefixedId(ID_PREFIXES.product).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    sellerId: prefixedId(ID_PREFIXES.seller),
    productTypeId: prefixedId(ID_PREFIXES.product_type),
    name: varchar().notNull().default(''),
    slug: varchar(),
    description: text(),
    status: varchar({ enum: PRODUCT_STATUSES }).$type<ProductStatus>().notNull().default('draft'),
    availableOn: timestamp(),
    makeActiveAt: timestamp(),
    discontinueOn: timestamp(),
    /** Which of the store's markets sell the product; null means all of them. */
    marketAvailability: varchar({ enum: ['all_except', 'only'] }),
    giftCard: boolean().notNull().default(false),
    defaultVariantId: prefixedId(ID_PREFIXES.variant),
    primaryMediaId: prefixedId(ID_PREFIXES.media),
    taxCategoryId: prefixedId(ID_PREFIXES.tax_category),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile),
    metaTitle: varchar(),
    metaDescription: text(),
    metaKeywords: varchar(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.availableOn),
    index().on(t.defaultVariantId),
    index().on(t.deletedAt),
    index().on(t.deliveryProfileId),
    index().on(t.discontinueOn),
    index().on(t.giftCard),
    index().on(t.makeActiveAt),
    index().on(t.marketAvailability).where(sql`${t.marketAvailability} is not null`),
    index().on(t.name),
    index().on(t.primaryMediaId),
    index().on(t.productTypeId),
    index().on(t.sellerId),
    uniqueIndex().on(t.slug),
    index().on(t.status),
    index().on(t.status, t.deletedAt),
    index().on(t.storeId),
    index().on(t.taxCategoryId),
  ],
)

export type Product = typeof products.$inferSelect
export type ProductId = Product['id']
export type { ProductStatus }

export const productFilters = {
  /** Published by the merchant; `availableOn` may still be ahead. */
  active: { status: 'active' },
  /** Submitted by a seller and not approved yet. */
  inReview: { status: { in: ['proposed', 'rejected'] } },
} satisfies Record<string, { status: ProductStatus | { in: ProductStatus[] } }>
