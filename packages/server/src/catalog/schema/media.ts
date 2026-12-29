import { MEDIA_TYPES } from '@spree/core'
import { index, integer, numeric, snakeCase, text, timestamp, varchar } from 'drizzle-orm/pg-core'
import { metadata, polymorphicId, prefixedId, typeName } from '../../db/columns'

/** An image or a video. One without a `viewableId` is in the library, not placed yet. */
export const media = snakeCase.table(
  'spree_media',
  {
    id: prefixedId('media').primaryKey(),
    storeId: prefixedId('store'),
    viewableType: typeName<'product' | 'variant' | 'category' | 'collection'>(),
    viewableId: polymorphicId({
      product: 'prod',
      variant: 'variant',
      category: 'ctg',
      collection: 'coll',
    }),
    position: integer(),
    mediaType: varchar({ enum: MEDIA_TYPES }),
    alt: text(),
    focalPointX: numeric({ precision: 5, scale: 4 }),
    focalPointY: numeric({ precision: 5, scale: 4 }),
    /** The page of a video hosted elsewhere. */
    externalVideoUrl: varchar(),
    /** Where the file was imported from. */
    externalUrl: text(),
    metadata: metadata(),
    createdAt: timestamp(),
    updatedAt: timestamp(),
  },
  (t) => [
    index().on(t.mediaType),
    index().on(t.position),
    index().on(t.storeId),
    index().on(t.viewableId),
  ],
)

export type Media = typeof media.$inferSelect
export type MediaId = Media['id']
