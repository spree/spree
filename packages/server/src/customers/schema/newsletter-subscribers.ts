import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

export const newsletterSubscribers = snakeCase.table(
  'spree_newsletter_subscribers',
  {
    id: prefixedId(ID_PREFIXES.newsletter_subscriber).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    email: varchar().notNull(),
    verifiedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customerId),
    uniqueIndex().on(t.email, t.storeId),
    index().on(t.storeId),
    index().on(t.verifiedAt),
  ],
)

export type NewsletterSubscriber = typeof newsletterSubscribers.$inferSelect
export type NewsletterSubscriberId = NewsletterSubscriber['id']
