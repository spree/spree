import { index, snakeCase, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

/** Which of a product's media show a variant. */
export const variantMedia = snakeCase.table(
  'spree_variant_media',
  {
    variantId: prefixedId('variant').notNull(),
    mediaId: prefixedId('media').notNull(),
    ...timestamps,
  },
  (t) => [index().on(t.mediaId), uniqueIndex().on(t.variantId, t.mediaId)],
)

export type VariantMedia = typeof variantMedia.$inferSelect
