import { ID_PREFIXES } from '@spree/core'
import { index, jsonb, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { integerEnum, preferences, prefixedId, timestamps, typeName } from '../../db/columns'

const EXPORT_CLASSES = {
  carts: 'Spree::Exports::Carts',
  coupon_codes: 'Spree::Exports::CouponCodes',
  customers: 'Spree::Exports::Customers',
  gift_cards: 'Spree::Exports::GiftCards',
  invoices: 'Spree::Exports::Invoices',
  newsletter_subscribers: 'Spree::Exports::NewsletterSubscribers',
  orders: 'Spree::Exports::Orders',
  price_list_prices: 'Spree::Exports::PriceListPrices',
  product_translations: 'Spree::Exports::ProductTranslations',
  products: 'Spree::Exports::Products',
  purchase_orders: 'Spree::Exports::PurchaseOrders',
  report: 'Spree::Exports::Report',
}

export const exports = snakeCase.table(
  'spree_exports',
  {
    id: prefixedId(ID_PREFIXES.export).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    type: typeName(EXPORT_CLASSES).notNull(),
    userId: prefixedId(ID_PREFIXES.admin_user),
    sellerId: prefixedId(ID_PREFIXES.seller),
    /** The filters of the list that was exported. */
    searchParams: jsonb().$type<Record<string, unknown>>(),
    format: integerEnum({ csv: 0 }).notNull(),
    preferences: preferences(),
    ...timestamps,
  },
  (t) => [
    index().on(t.format),
    uniqueIndex().on(t.number),
    index().on(t.sellerId),
    index().on(t.storeId),
    index().on(t.storeId, t.sellerId),
    index().on(t.userId),
  ],
)

export type Export = typeof exports.$inferSelect
export type ExportId = Export['id']
