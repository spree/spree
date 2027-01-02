import { ID_PREFIXES } from '@spree/core'
import { boolean, index, snakeCase, timestamp, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

/** Shows a product on a sales channel. */
export const productPublications = snakeCase.table(
  'spree_product_publications',
  {
    id: prefixedId(ID_PREFIXES.product_publication).primaryKey(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    announced: boolean(),
    publishedAt: timestamp(),
    unpublishedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.announced, t.unpublishedAt, t.publishedAt),
    index().on(t.channelId),
    index().on(t.productId),
    uniqueIndex().on(t.productId, t.channelId),
  ],
)

export type ProductPublication = typeof productPublications.$inferSelect
export type ProductPublicationId = ProductPublication['id']
