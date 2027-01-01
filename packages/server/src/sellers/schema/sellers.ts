import {
  ID_PREFIXES,
  PAYOUT_SCHEDULE_INTERVALS,
  SELLER_STATUSES,
  type SellerStatus,
  TAX_REMITTANCES,
} from '@spree/core'
import { index, snakeCase, text, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  metadata,
  money,
  prefixedId,
  softDelete,
  timestamps,
  translationColumns,
} from '../../db/columns'

export const sellers = snakeCase.table(
  'spree_sellers',
  {
    id: prefixedId(ID_PREFIXES.seller).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    slug: varchar().notNull(),
    status: varchar({ enum: SELLER_STATUSES }).$type<SellerStatus>().notNull().default('pending'),
    billingAddressId: prefixedId(ID_PREFIXES.address),
    contactEmail: varchar(),
    billingEmail: varchar(),
    about: text(),
    payoutsScheduleInterval: varchar({ enum: PAYOUT_SCHEDULE_INTERVALS }),
    minimumPayoutAmount: money(),
    taxRemittance: varchar({ enum: TAX_REMITTANCES }).notNull().default('seller'),
    legalName: varchar(),
    registrationNumber: varchar(),
    termsAcceptedAt: timestamp(),
    holidayModeUntil: timestamp(),
    payoutsEnabledAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.billingAddressId),
    index().on(t.deletedAt),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.slug),
    index().on(t.storeId, t.status),
  ],
)

export type Seller = typeof sellers.$inferSelect
export type SellerId = Seller['id']

/** The text of a seller in one language. */
export const sellerTranslations = snakeCase.table(
  'spree_seller_translations',
  {
    name: varchar(),
    sellerId: prefixedId(ID_PREFIXES.seller, 'spree_seller_id').notNull(),
    about: text(),
    ...translationColumns,
    ...softDelete,
  },
  (t) => [index().on(t.locale), uniqueIndex().on(t.sellerId, t.locale)],
)

export type SellerTranslation = typeof sellerTranslations.$inferSelect
