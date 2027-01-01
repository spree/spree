import { ID_PREFIXES, PRODUCT_SUBMISSION_STATUSES, type ProductSubmissionStatus } from '@spree/core'
import { index, snakeCase, text, timestamp, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

/** A seller's request to have a product approved. */
export const productSubmissions = snakeCase.table(
  'spree_product_submissions',
  {
    id: prefixedId(ID_PREFIXES.product_submission).primaryKey(),
    status: varchar({ enum: PRODUCT_SUBMISSION_STATUSES })
      .$type<ProductSubmissionStatus>()
      .$type<ProductSubmissionStatus>()
      .notNull()
      .default('pending'),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    submittedById: prefixedId(ID_PREFIXES.admin_user),
    reviewedById: prefixedId(ID_PREFIXES.admin_user),
    reviewNote: text(),
    reviewedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.productId),
    index().on(t.productId, t.createdAt),
    index().on(t.reviewedById),
    index().on(t.submittedById),
  ],
)

export type ProductSubmission = typeof productSubmissions.$inferSelect
export type ProductSubmissionId = ProductSubmission['id']
