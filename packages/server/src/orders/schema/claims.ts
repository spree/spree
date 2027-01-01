import { CLAIM_RESOLUTIONS, CLAIM_STATUSES, type ClaimStatus, ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  metadata,
  money,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const claims = snakeCase.table(
  'spree_claims',
  {
    id: prefixedId(ID_PREFIXES.claim).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    status: varchar({ enum: CLAIM_STATUSES }).$type<ClaimStatus>().notNull().default('open'),
    orderId: prefixedId(ID_PREFIXES.order).notNull(),
    reasonId: prefixedId(ID_PREFIXES.claim_reason),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    resolution: varchar({ enum: CLAIM_RESOLUTIONS }),
    memo: text(),
    approvedAt: timestamp(),
    resolvedAt: timestamp(),
    deniedAt: timestamp(),
    canceledAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.createdById),
    index().on(t.createdByType, t.createdById),
    uniqueIndex().on(t.number),
    index().on(t.orderId),
    index().on(t.reasonId),
    index().on(t.status),
    index().on(t.storeId),
  ],
)

export type Claim = typeof claims.$inferSelect
export type ClaimId = Claim['id']

export const claimLineItems = snakeCase.table(
  'spree_claim_line_items',
  {
    id: prefixedId(ID_PREFIXES.claim_line_item).primaryKey(),
    claimId: prefixedId(ID_PREFIXES.claim).notNull(),
    lineItemId: prefixedId(ID_PREFIXES.line_item).notNull(),
    variantId: prefixedId(ID_PREFIXES.variant).notNull(),
    replacementVariantId: prefixedId(ID_PREFIXES.variant),
    quantity: integer().notNull().default(1),
    sendReplacement: boolean().notNull().default(false),
    refundAmount: money().notNull().default('0'),
    description: text(),
    includedTaxTotal: money().notNull().default('0'),
    additionalTaxTotal: money().notNull().default('0'),
    ...timestamps,
  },
  (t) => [
    index().on(t.claimId),
    index().on(t.lineItemId),
    index().on(t.replacementVariantId),
    index().on(t.variantId),
  ],
)

export type ClaimLineItem = typeof claimLineItems.$inferSelect
export type ClaimLineItemId = ClaimLineItem['id']

export const claimReasons = snakeCase.table(
  'spree_claim_reasons',
  {
    id: prefixedId(ID_PREFIXES.claim_reason).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    active: boolean().notNull().default(true),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), uniqueIndex().on(t.storeId, t.name)],
)

export type ClaimReason = typeof claimReasons.$inferSelect
export type ClaimReasonId = ClaimReason['id']
