import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

/** A market the product is sold in, or kept out of: `marketAvailability` of the product says which. */
export const productMarketAvailabilities = snakeCase.table(
  'spree_product_market_availabilities',
  {
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    marketId: prefixedId(ID_PREFIXES.market).notNull(),
    ...timestamps,
  },
  (t) => [index().on(t.marketId), uniqueIndex().on(t.productId, t.marketId)],
)

export type ProductMarketAvailability = typeof productMarketAvailabilities.$inferSelect
