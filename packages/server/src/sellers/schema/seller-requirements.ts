import { ID_PREFIXES, SELLER_REQUIREMENT_SUBMISSION_STATUSES } from '@spree/core'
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
import { metadata, preferences, prefixedId, timestamps, typeName } from '../../db/columns'

const SELLER_REQUIREMENT_CLASSES = {
  accept_terms: 'Spree::SellerRequirements::AcceptTerms',
  attestation: 'Spree::SellerRequirements::Attestation',
  billing_address: 'Spree::SellerRequirements::BillingAddress',
  complete_profile: 'Spree::SellerRequirements::CompleteProfile',
  delivery_method: 'Spree::SellerRequirements::DeliveryMethod',
  document: 'Spree::SellerRequirements::Document',
  minimum_products: 'Spree::SellerRequirements::MinimumProducts',
  operator_review: 'Spree::SellerRequirements::OperatorReview',
  package_type: 'Spree::SellerRequirements::PackageType',
  payout_account: 'Spree::SellerRequirements::PayoutAccount',
  policy: 'Spree::SellerRequirements::Policy',
  required_custom_fields: 'Spree::SellerRequirements::RequiredCustomFields',
  returns_address: 'Spree::SellerRequirements::ReturnsAddress',
}

/** What a seller must provide before they can sell. */
export const sellerRequirements = snakeCase.table(
  'spree_seller_requirements',
  {
    id: prefixedId(ID_PREFIXES.seller_requirement).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar(),
    type: typeName(SELLER_REQUIREMENT_CLASSES).notNull(),
    description: text(),
    position: integer().notNull(),
    active: boolean().notNull(),
    required: boolean().notNull(),
    preferences: preferences(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.storeId), index().on(t.storeId, t.position), index().on(t.storeId, t.type)],
)

export type SellerRequirement = typeof sellerRequirements.$inferSelect
export type SellerRequirementId = SellerRequirement['id']

export const sellerRequirementCustomFields = snakeCase.table(
  'spree_seller_requirement_custom_fields',
  {
    sellerRequirementId: prefixedId(ID_PREFIXES.seller_requirement).notNull(),
    customFieldDefinitionId: prefixedId(ID_PREFIXES.custom_field_definition).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.customFieldDefinitionId),
    uniqueIndex().on(t.sellerRequirementId, t.customFieldDefinitionId),
  ],
)

export type SellerRequirementCustomField = typeof sellerRequirementCustomFields.$inferSelect

/** A seller's answer to a requirement. */
export const sellerRequirementSubmissions = snakeCase.table(
  'spree_seller_requirement_submissions',
  {
    id: prefixedId(ID_PREFIXES.seller_requirement_submission).primaryKey(),
    status: varchar({ enum: SELLER_REQUIREMENT_SUBMISSION_STATUSES }).notNull(),
    sellerId: prefixedId(ID_PREFIXES.seller).notNull(),
    sellerRequirementId: prefixedId(ID_PREFIXES.seller_requirement).notNull(),
    submittedById: prefixedId(ID_PREFIXES.admin_user),
    reviewedById: prefixedId(ID_PREFIXES.admin_user),
    note: text(),
    reviewNote: text(),
    reference: varchar(),
    reviewedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.reviewedById),
    index().on(t.sellerId),
    index().on(t.sellerId, t.sellerRequirementId, t.createdAt),
    index().on(t.sellerRequirementId),
    index().on(t.submittedById),
  ],
)

export type SellerRequirementSubmission = typeof sellerRequirementSubmissions.$inferSelect
export type SellerRequirementSubmissionId = SellerRequirementSubmission['id']
