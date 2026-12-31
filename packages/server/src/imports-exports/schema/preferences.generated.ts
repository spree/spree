// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, SettingsByType } from '../../db/preferences'

export const EXPORT_PREFERENCES = {
  carts: {
    resultsUrl: { type: 'string', nullable: true },
  },
  coupon_codes: {
    resultsUrl: { type: 'string', nullable: true },
  },
  customers: {
    resultsUrl: { type: 'string', nullable: true },
  },
  gift_cards: {
    resultsUrl: { type: 'string', nullable: true },
  },
  invoices: {
    resultsUrl: { type: 'string', nullable: true },
    includesCommissionInvoices: { type: 'boolean', default: false },
  },
  newsletter_subscribers: {
    resultsUrl: { type: 'string', nullable: true },
  },
  orders: {
    resultsUrl: { type: 'string', nullable: true },
  },
  price_list_prices: {
    resultsUrl: { type: 'string', nullable: true },
  },
  product_translations: {
    resultsUrl: { type: 'string', nullable: true },
  },
  products: {
    resultsUrl: { type: 'string', nullable: true },
  },
  purchase_orders: {
    resultsUrl: { type: 'string', nullable: true },
  },
  report: {
    resultsUrl: { type: 'string', nullable: true },
  },
} as const satisfies Declarations

/** The settings of each export, by its `type`. Add your own by declaration merging. */
export interface ExportPreferencesMap extends SettingsByType<typeof EXPORT_PREFERENCES> {}

export const IMPORT_PREFERENCES = {
  customers: {
    delimiter: { type: 'string', default: ',' },
    inline: { type: 'boolean', default: false },
    skipEvents: { type: 'boolean', default: false },
    resultsUrl: { type: 'string', nullable: true },
  },
  price_list_prices: {
    delimiter: { type: 'string', default: ',' },
    inline: { type: 'boolean', default: false },
    skipEvents: { type: 'boolean', default: false },
    resultsUrl: { type: 'string', nullable: true },
    priceListId: { type: 'id', prefix: 'pl', nullable: true },
  },
  product_translations: {
    delimiter: { type: 'string', default: ',' },
    inline: { type: 'boolean', default: false },
    skipEvents: { type: 'boolean', default: false },
    resultsUrl: { type: 'string', nullable: true },
  },
  products: {
    delimiter: { type: 'string', default: ',' },
    inline: { type: 'boolean', default: false },
    skipEvents: { type: 'boolean', default: false },
    resultsUrl: { type: 'string', nullable: true },
  },
  purchase_orders: {
    delimiter: { type: 'string', default: ',' },
    inline: { type: 'boolean', default: false },
    skipEvents: { type: 'boolean', default: false },
    resultsUrl: { type: 'string', nullable: true },
  },
} as const satisfies Declarations

/** The settings of each import, by its `type`. Add your own by declaration merging. */
export interface ImportPreferencesMap extends SettingsByType<typeof IMPORT_PREFERENCES> {}
