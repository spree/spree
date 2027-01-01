import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

export const wishlists = snakeCase.table(
  'spree_wishlists',
  {
    id: prefixedId(ID_PREFIXES.wishlist).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    customerId: prefixedId(ID_PREFIXES.customer),
    isPrivate: boolean().notNull().default(true),
    isDefault: boolean().notNull().default(false),
    ...timestamps,
  },
  (t) => [index().on(t.customerId), index().on(t.customerId, t.isDefault), index().on(t.storeId)],
)

export type Wishlist = typeof wishlists.$inferSelect
export type WishlistId = Wishlist['id']

export const wishlistItems = snakeCase.table(
  'spree_wishlist_items',
  {
    id: prefixedId(ID_PREFIXES.wishlist_item).primaryKey(),
    variantId: prefixedId(ID_PREFIXES.variant),
    wishlistId: prefixedId(ID_PREFIXES.wishlist),
    quantity: integer().notNull().default(1),
    ...timestamps,
  },
  (t) => [
    index().on(t.variantId),
    uniqueIndex().on(t.variantId, t.wishlistId),
    index().on(t.wishlistId),
  ],
)

export type WishlistItem = typeof wishlistItems.$inferSelect
export type WishlistItemId = WishlistItem['id']
