import {
  ID_PREFIXES,
  SELLER_PAYOUT_STATUSES,
  SELLER_TRANSFER_KINDS,
  SELLER_TRANSFER_STATUSES,
  type SellerPayoutStatus,
  type SellerTransferStatus,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, timestamps, typeName } from '../../db/columns'

const PAYOUT_PROVIDERS = ['system'] as const

export const sellerPayouts = snakeCase.table(
  'spree_seller_payouts',
  {
    id: prefixedId(ID_PREFIXES.seller_payout).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    status: varchar({ enum: SELLER_PAYOUT_STATUSES })
      .$type<SellerPayoutStatus>()
      .notNull()
      .default('pending'),
    sellerId: prefixedId(ID_PREFIXES.seller).notNull(),
    amount: money().notNull().default('0'),
    currency: varchar().notNull(),
    provider: typeName(PAYOUT_PROVIDERS, {
      module: 'Spree::PayoutProvider',
      family: 'PayoutProvider',
    }).notNull(),
    reference: varchar(),
    periodStart: timestamp(),
    periodEnd: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    uniqueIndex().on(t.provider, t.reference).where(sql`${t.reference} is not null`),
    index().on(t.sellerId),
    index().on(t.sellerId, t.createdAt),
    index().on(t.sellerId, t.currency, t.status),
    index().on(t.storeId),
  ],
)

export type SellerPayout = typeof sellerPayouts.$inferSelect
export type SellerPayoutId = SellerPayout['id']

/** What a seller earned on an order that shipped, or gave back after a refund. A payout pays several. */
export const sellerTransfers = snakeCase.table(
  'spree_seller_transfers',
  {
    id: prefixedId(ID_PREFIXES.seller_transfer).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    kind: varchar({ enum: SELLER_TRANSFER_KINDS }).notNull(),
    status: varchar({ enum: SELLER_TRANSFER_STATUSES })
      .$type<SellerTransferStatus>()
      .notNull()
      .default('pending'),
    sellerId: prefixedId(ID_PREFIXES.seller).notNull(),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    payoutId: prefixedId(ID_PREFIXES.seller_payout),
    reversedFromId: prefixedId(ID_PREFIXES.seller_transfer),
    refundId: prefixedId(ID_PREFIXES.refund),
    storeCreditId: prefixedId(ID_PREFIXES.store_credit),
    amount: money().notNull().default('0'),
    currency: varchar().notNull(),
    provider: typeName(PAYOUT_PROVIDERS, {
      module: 'Spree::PayoutProvider',
      family: 'PayoutProvider',
    }).notNull(),
    reference: varchar(),
    /** What the provider moved, which may be in another currency. */
    settledAmount: money().notNull(),
    settledCurrency: varchar().notNull(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    uniqueIndex().on(t.orderId).where(sql`${t.kind} = 'earning'`),
    index().on(t.orderId),
    index().on(t.payoutId),
    uniqueIndex().on(t.provider, t.reference).where(sql`${t.reference} is not null`),
    uniqueIndex().on(t.refundId),
    index().on(t.reversedFromId),
    index().on(t.sellerId),
    index().on(t.sellerId, t.createdAt),
    index().on(t.sellerId, t.currency, t.status),
    index().on(t.sellerId, t.settledCurrency, t.status),
    uniqueIndex().on(t.storeCreditId),
    index().on(t.storeId),
  ],
)

export type SellerTransfer = typeof sellerTransfers.$inferSelect
export type SellerTransferId = SellerTransfer['id']
