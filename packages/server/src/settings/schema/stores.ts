import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import type { z } from 'zod'
import {
  metadata,
  preferences,
  prefixedId,
  softDelete,
  timestamps,
  translationColumns,
} from '../../db/columns'
import type { storePreferences } from './preferences.generated'

export const stores = snakeCase.table(
  'spree_stores',
  {
    id: prefixedId(ID_PREFIXES.store).primaryKey(),
    name: varchar(),
    code: varchar(),
    url: varchar(),
    metaDescription: text(),
    metaKeywords: text(),
    seoTitle: varchar(),
    mailFromAddress: varchar(),
    defaultCurrency: varchar(),
    /** Codes separated by commas. */
    supportedCurrencies: varchar(),
    facebook: varchar(),
    twitter: varchar(),
    instagram: varchar(),
    defaultLocale: varchar(),
    customerSupportEmail: varchar(),
    description: text(),
    address: text(),
    contactPhone: varchar(),
    newOrderNotificationsEmail: varchar(),
    /** Codes separated by commas. */
    supportedLocales: varchar(),
    defaultCountryCode: varchar(),
    preferences: preferences<z.input<typeof storePreferences>>(['signing_private_key']),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [uniqueIndex().on(t.code), index().on(t.deletedAt), index().on(t.url)],
)

export type Store = typeof stores.$inferSelect
export type StoreId = Store['id']

/** The text of a store in one language. */
export const storeTranslations = snakeCase.table(
  'spree_store_translations',
  {
    name: varchar(),
    storeId: prefixedId(ID_PREFIXES.store, 'spree_store_id')
      .notNull()
      .references(() => stores.id),
    metaDescription: text(),
    metaKeywords: text(),
    seoTitle: varchar(),
    facebook: varchar(),
    twitter: varchar(),
    instagram: varchar(),
    customerSupportEmail: varchar(),
    description: text(),
    address: text(),
    contactPhone: varchar(),
    newOrderNotificationsEmail: varchar(),
    ...translationColumns,
    ...softDelete,
  },
  (t) => [index().on(t.deletedAt), index().on(t.locale), uniqueIndex().on(t.storeId, t.locale)],
)

export type StoreTranslation = typeof storeTranslations.$inferSelect
