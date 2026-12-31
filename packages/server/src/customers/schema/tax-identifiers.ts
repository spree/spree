import {
  ID_PREFIXES,
  TAX_IDENTIFIER_SOURCES,
  TAX_IDENTIFIER_VALIDATION_STATUSES,
} from '@spree/core'
import { sql } from 'drizzle-orm'
import { index, jsonb, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

const OWNER_TYPES = ['business_entity', 'cart', 'company', 'customer', 'order', 'seller'] as const

/** A VAT or business number. */
export const taxIdentifiers = snakeCase.table(
  'spree_tax_identifiers',
  {
    id: prefixedId(ID_PREFIXES.tax_identifier).primaryKey(),
    kind: varchar().notNull(),
    ownerType: typeName<(typeof OWNER_TYPES)[number]>().notNull(),
    ownerId: polymorphicId(OWNER_TYPES).notNull(),
    value: varchar().notNull(),
    validationStatus: varchar({ enum: TAX_IDENTIFIER_VALIDATION_STATUSES }),
    /** What the registry answered. */
    validationEvidence: jsonb().$type<Record<string, unknown>>(),
    source: varchar({ enum: TAX_IDENTIFIER_SOURCES }),
    validatedAt: timestamp(),
    /** When the company last changed the number from the storefront; null once staff change it. */
    customerChangedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.ownerType, t.ownerId),
    uniqueIndex()
      .on(t.ownerType, t.ownerId, t.kind)
      .where(sql`${t.ownerType} <> 'Spree::BusinessEntity'`),
    uniqueIndex().on(t.ownerType, t.ownerId, t.kind, t.value),
  ],
)

export type TaxIdentifier = typeof taxIdentifiers.$inferSelect
export type TaxIdentifierId = TaxIdentifier['id']
