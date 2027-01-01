import { ID_PREFIXES } from '@spree/core'
import {
  date,
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import { money, prefixedId, timestamps } from '../../db/columns'

export const giftCards = snakeCase.table(
  'spree_gift_cards',
  {
    id: prefixedId(ID_PREFIXES.gift_card).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    /** A card past `expiresAt` keeps its status. */
    status: varchar({ enum: ['active', 'partially_redeemed', 'redeemed', 'canceled'] }).notNull(),
    customerId: prefixedId(ID_PREFIXES.customer),
    giftCardBatchId: prefixedId(ID_PREFIXES.gift_card_batch),
    createdById: prefixedId(ID_PREFIXES.admin_user),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    amount: money().notNull(),
    amountAuthorized: money().notNull().default('0'),
    amountUsed: money().notNull().default('0'),
    currency: varchar().notNull(),
    expiresAt: date(),
    redeemedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.createdById),
    index().on(t.customerId),
    index().on(t.expiresAt),
    index().on(t.giftCardBatchId),
    index().on(t.lineItemId),
    index().on(t.redeemedAt),
    index().on(t.status),
    index().on(t.storeId),
  ],
)

export type GiftCard = typeof giftCards.$inferSelect
export type GiftCardId = GiftCard['id']

export const giftCardBatches = snakeCase.table(
  'spree_gift_card_batches',
  {
    id: prefixedId(ID_PREFIXES.gift_card_batch).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    createdById: prefixedId(ID_PREFIXES.admin_user),
    codesCount: integer().notNull().default(1),
    amount: money().notNull(),
    currency: varchar().notNull(),
    prefix: varchar(),
    expiresAt: date(),
    ...timestamps,
  },
  (t) => [index().on(t.createdById), index().on(t.storeId)],
)

export type GiftCardBatch = typeof giftCardBatches.$inferSelect
export type GiftCardBatchId = GiftCardBatch['id']

export const giftCardRecipients = snakeCase.table(
  'spree_gift_card_recipients',
  {
    id: prefixedId(ID_PREFIXES.gift_card_recipient).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar(),
    lineItemId: prefixedId(ID_PREFIXES.line_item).notNull(),
    email: varchar().notNull(),
    message: text(),
    sendAt: timestamp(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.lineItemId), index().on(t.storeId, t.email)],
)

export type GiftCardRecipient = typeof giftCardRecipients.$inferSelect
export type GiftCardRecipientId = GiftCardRecipient['id']
