import {
  DATA_REQUEST_KINDS,
  DATA_REQUEST_STATUSES,
  type DataRequestStatus,
  ID_PREFIXES,
} from '@spree/core'
import { index, snakeCase, text, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps } from '../../db/columns'

export const dataRequests = snakeCase.table(
  'spree_data_requests',
  {
    id: prefixedId(ID_PREFIXES.data_request).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    number: varchar().notNull(),
    kind: varchar({ enum: DATA_REQUEST_KINDS }).notNull(),
    status: varchar({ enum: DATA_REQUEST_STATUSES })
      .$type<DataRequestStatus>()
      .notNull()
      .default('pending'),
    customerId: prefixedId(ID_PREFIXES.customer).notNull(),
    requestedById: prefixedId(ID_PREFIXES.admin_user),
    email: varchar().notNull(),
    errorMessage: text(),
    requestedAt: timestamp().notNull(),
    completedAt: timestamp(),
    expiresAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customerId),
    index().on(t.customerId, t.kind, t.status),
    index().on(t.requestedById),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.number),
  ],
)

export type DataRequest = typeof dataRequests.$inferSelect
export type DataRequestId = DataRequest['id']
