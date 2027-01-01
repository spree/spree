import { CONSENT_SOURCES, ID_PREFIXES } from '@spree/core'
import { boolean, index, jsonb, snakeCase, timestamp, varchar } from 'drizzle-orm/pg-core'
import { polymorphicId, prefixedId, timestamps, typeName } from '../../db/columns'

/** Stored as Ruby wrote it, so its keys are snake_case. */
export interface ConsentDocument {
  slug: string
  name: string
  locale: string
  body: string
  /** SHA-256 of `body`. */
  digest: string
  updated_at: string | null
}

/** Proof that a person agreed to something, and to which text. */
export const consentRecords = snakeCase.table(
  'spree_consent_records',
  {
    id: prefixedId(ID_PREFIXES.consent_record).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    ownerType: typeName<'customer' | 'order'>().notNull(),
    ownerId: polymorphicId(['customer', 'order']).notNull(),
    purpose: varchar().notNull(),
    source: varchar({ enum: CONSENT_SOURCES }).notNull(),
    accepted: boolean().notNull().default(true),
    email: varchar(),
    /** The texts the person agreed to, as they read at the time. */
    documents: jsonb().$type<ConsentDocument[]>(),
    recordedAt: timestamp().notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.ownerType, t.ownerId),
    index().on(t.storeId),
    index().on(t.storeId, t.purpose, t.recordedAt),
  ],
)

export type ConsentRecord = typeof consentRecords.$inferSelect
export type ConsentRecordId = ConsentRecord['id']
