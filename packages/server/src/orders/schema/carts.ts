import { boolean, index, integer, snakeCase, text, timestamp, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

export const carts = snakeCase.table(
  'spree_carts',
  {
    id: prefixedId('cart').primaryKey(),
    storeId: prefixedId('store').notNull(),
    marketId: prefixedId('mkt').notNull(),
    channelId: prefixedId('ch').notNull(),
    customerId: prefixedId('cust'),
    companyId: prefixedId('comp'),
    email: varchar(),
    currency: varchar().notNull(),
    locale: varchar().notNull(),
    completedAt: timestamp(),
    billAddressId: prefixedId('addr'),
    shipAddressId: prefixedId('addr'),
    preferredStockLocationId: prefixedId('sloc'),
    customerNote: text(),
    poNumber: varchar(),
    acceptMarketing: boolean(),
    couponCode: varchar(),
    giftCardId: prefixedId('gc'),
    totalQuantity: integer(),
    itemTotal: money(),
    deliveryTotal: money(),
    feeTotal: money(),
    discountTotal: money(),
    adjustmentTotal: money(),
    includedTaxTotal: money(),
    additionalTaxTotal: money(),
    total: money(),
    paymentTotal: money(),
    agentUserAgent: varchar(),
    agentProfileUrl: varchar(),
    agentVerified: boolean().notNull(),
    agentHandedOffAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.agentUserAgent),
    index().on(t.channelId),
    index().on(t.companyId),
    index().on(t.completedAt),
    index().on(t.customerId),
    index().on(t.giftCardId),
    index().on(t.marketId),
    index().on(t.storeId),
    index().on(t.storeId, t.createdAt),
    index().on(t.updatedAt),
  ],
)

export type Cart = typeof carts.$inferSelect
export type CartId = Cart['id']

export const cartFilters = {
  /** Became an order. */
  complete: { completedAt: { isNotNull: true } },
  /** Still open, or abandoned. */
  incomplete: { completedAt: { isNull: true } },
} as const
