// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import { z } from 'zod'
import { boolean, id, orNull } from '../../db/stored-values'

/** The settings of each export, by its `type`. */
export const exportPreferences = {
  carts: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  coupon_codes: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  customers: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  gift_cards: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  invoices: z.object({
    resultsUrl: z.string().nullable().default(null),
    includesCommissionInvoices: boolean().default(false),
  }),
  newsletter_subscribers: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  orders: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  price_list_prices: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  product_translations: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  products: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  purchase_orders: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
  report: z.object({
    resultsUrl: z.string().nullable().default(null),
  }),
}

/** The settings of each import, by its `type`. */
export const importPreferences = {
  customers: z.object({
    resultsUrl: z.string().nullable().default(null),
    delimiter: z.string().default(','),
    inline: boolean().default(false),
    skipEvents: boolean().default(false),
  }),
  price_list_prices: z.object({
    resultsUrl: z.string().nullable().default(null),
    delimiter: z.string().default(','),
    inline: boolean().default(false),
    skipEvents: boolean().default(false),
    priceListId: orNull(id('pl')).default(null),
  }),
  product_translations: z.object({
    resultsUrl: z.string().nullable().default(null),
    delimiter: z.string().default(','),
    inline: boolean().default(false),
    skipEvents: boolean().default(false),
  }),
  products: z.object({
    resultsUrl: z.string().nullable().default(null),
    delimiter: z.string().default(','),
    inline: boolean().default(false),
    skipEvents: boolean().default(false),
  }),
  purchase_orders: z.object({
    resultsUrl: z.string().nullable().default(null),
    delimiter: z.string().default(','),
    inline: boolean().default(false),
    skipEvents: boolean().default(false),
  }),
}
