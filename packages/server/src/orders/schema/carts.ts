import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, text, timestamp, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps } from '../../db/columns'

export const carts = snakeCase.table(
  'spree_carts',
  {
    id: prefixedId(ID_PREFIXES.cart).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    marketId: prefixedId(ID_PREFIXES.market).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    companyId: prefixedId(ID_PREFIXES.company),
    email: varchar(),
    currency: varchar().notNull(),
    locale: varchar().notNull(),
    completedAt: timestamp(),
    billAddressId: prefixedId(ID_PREFIXES.address),
    shipAddressId: prefixedId(ID_PREFIXES.address),
    preferredStockLocationId: prefixedId(ID_PREFIXES.stock_location),
    customerNote: text(),
    poNumber: varchar(),
    acceptMarketing: boolean(),
    couponCode: varchar(),
    giftCardId: prefixedId(ID_PREFIXES.gift_card),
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
