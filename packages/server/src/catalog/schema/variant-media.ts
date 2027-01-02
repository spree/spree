import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

/** Which of a product's media show a variant. */
export const variantMedia = snakeCase.table(
  'spree_variant_media',
  {
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    mediaId: prefixedId(ID_PREFIXES.media).notNull(),
    ...timestamps,
  },
  (t) => [index().on(t.mediaId), uniqueIndex().on(t.variantId, t.mediaId)],
)

export type VariantMedia = typeof variantMedia.$inferSelect
