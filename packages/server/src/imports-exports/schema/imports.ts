import {
  ID_PREFIXES,
  IMPORT_ROW_STATUSES,
  IMPORT_STATUSES,
  type ImportRowStatus,
  type ImportStatus,
} from '@spree/core'
import { index, integer, snakeCase, text, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import { IMPORT_PREFERENCES, type ImportPreferencesMap } from './preferences.generated'

const IMPORT_TYPES = [
  'customers',
  'price_list_prices',
  'product_translations',
  'products',
  'purchase_orders',
] as const

export const imports = snakeCase.table(
  'spree_imports',
  {
    id: prefixedId(ID_PREFIXES.import).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    number: varchar().notNull(),
    type: typeName(IMPORT_TYPES, { module: 'Spree::Imports' }).notNull(),
    status: varchar({ enum: IMPORT_STATUSES }).$type<ImportStatus>().notNull(),
    userId: prefixedId(ID_PREFIXES.admin_user).notNull(),
    sellerId: prefixedId(ID_PREFIXES.seller),
    processingErrors: text(),
    rowsCount: integer().notNull(),
    preferences: preferences<PreferencesByType<ImportPreferencesMap>>(IMPORT_PREFERENCES, 'type'),
    ...timestamps,
  },
  (t) => [
    uniqueIndex().on(t.number),
    index().on(t.sellerId),
    index().on(t.status),
    index().on(t.storeId),
    index().on(t.storeId, t.sellerId),
    index().on(t.type),
    index().on(t.userId),
  ],
)

export type Import = typeof imports.$inferSelect
export type ImportId = Import['id']

export const importMappings = snakeCase.table(
  'spree_import_mappings',
  {
    id: prefixedId(ID_PREFIXES.import_mapping).primaryKey(),
    importId: prefixedId(ID_PREFIXES.import).notNull(),
    schemaField: varchar().notNull(),
    fileColumn: varchar(),
    ...timestamps,
  },
  (t) => [
    index().on(t.fileColumn),
    index().on(t.importId),
    uniqueIndex().on(t.importId, t.schemaField),
  ],
)

export type ImportMapping = typeof importMappings.$inferSelect
export type ImportMappingId = ImportMapping['id']

const ITEM_TYPES = ['customer', 'product', 'purchase_order', 'variant'] as const

export const importRows = snakeCase.table(
  'spree_import_rows',
  {
    id: prefixedId(ID_PREFIXES.import_row).primaryKey(),
    status: varchar({ enum: IMPORT_ROW_STATUSES }).$type<ImportRowStatus>().notNull(),
    importId: prefixedId(ID_PREFIXES.import).notNull(),
    itemType: typeName<(typeof ITEM_TYPES)[number]>(),
    itemId: polymorphicId(ITEM_TYPES),
    rowNumber: integer().notNull(),
    /** The row as JSON text. */
    data: text().notNull(),
    validationErrors: text(),
    ...timestamps,
  },
  (t) => [
    index().on(t.importId),
    uniqueIndex().on(t.importId, t.rowNumber),
    index().on(t.importId, t.status),
    index().on(t.itemType, t.itemId),
    index().on(t.status),
  ],
)

export type ImportRow = typeof importRows.$inferSelect
export type ImportRowId = ImportRow['id']
