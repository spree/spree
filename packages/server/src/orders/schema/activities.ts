import { ID_PREFIXES } from '@spree/core'
import { index, jsonb, snakeCase, text, timestamp, varchar } from 'drizzle-orm/pg-core'
import { ACTOR_TYPES, type Actor, polymorphicId, prefixedId, typeName } from '../../db/columns'

/** An entry of an order's or a customer's timeline: an event, or a comment by staff. */
export const activities = snakeCase.table(
  'spree_activities',
  {
    id: prefixedId(ID_PREFIXES.activity).primaryKey(),
    kind: varchar().notNull(),
    orderChangeId: prefixedId(ID_PREFIXES.order_change),
    subjectType: typeName<'customer' | 'order'>().notNull(),
    subjectId: polymorphicId(['customer', 'order']).notNull(),
    category: varchar().notNull(),
    actorType: typeName<Actor>(),
    actorId: polymorphicId(ACTOR_TYPES),
    body: text(),
    /** What the entry shows. Its keys depend on the kind. */
    details: jsonb().$type<Record<string, unknown>>(),
    createdAt: timestamp().notNull(),
    editedAt: timestamp(),
  },
  (t) => [
    index().on(t.actorType, t.actorId),
    index().on(t.orderChangeId),
    index().on(t.subjectType, t.subjectId, t.createdAt),
  ],
)

export type Activity = typeof activities.$inferSelect
export type ActivityId = Activity['id']
