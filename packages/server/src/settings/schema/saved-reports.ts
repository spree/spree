import { ID_PREFIXES } from '@spree/core'
import { boolean, index, jsonb, snakeCase, text, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

export const savedReports = snakeCase.table(
  'spree_saved_reports',
  {
    id: prefixedId(ID_PREFIXES.saved_report).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    userId: prefixedId(ID_PREFIXES.admin_user),
    description: text(),
    query: jsonb().$type<Record<string, unknown>>().notNull(),
    seeded: boolean().notNull().default(false),
    ...timestamps,
  },
  (t) => [index().on(t.userId)],
)

export type SavedReport = typeof savedReports.$inferSelect
export type SavedReportId = SavedReport['id']
