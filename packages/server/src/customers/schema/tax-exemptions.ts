import {
  ID_PREFIXES,
  TAX_EXEMPTION_CERTIFICATE_STATUSES,
  type TaxExemptionCertificateStatus,
} from '@spree/core'
import { boolean, index, snakeCase, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

export const taxExemptionReasons = snakeCase.table(
  'spree_tax_exemption_reasons',
  {
    id: prefixedId(ID_PREFIXES.tax_exemption_reason).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    code: varchar().notNull(),
    active: boolean().notNull().default(true),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.storeId, t.code), uniqueIndex().on(t.storeId, t.name)],
)

export type TaxExemptionReason = typeof taxExemptionReasons.$inferSelect
export type TaxExemptionReasonId = TaxExemptionReason['id']

export const taxExemptionCertificates = snakeCase.table(
  'spree_tax_exemption_certificates',
  {
    id: prefixedId(ID_PREFIXES.tax_exemption_certificate).primaryKey(),
    status: varchar({ enum: TAX_EXEMPTION_CERTIFICATE_STATUSES })
      .$type<TaxExemptionCertificateStatus>()
      .notNull()
      .default('pending'),
    companyId: prefixedId(ID_PREFIXES.company).notNull(),
    verifiedById: prefixedId(ID_PREFIXES.admin_user),
    taxExemptionReasonId: prefixedId(ID_PREFIXES.tax_exemption_reason),
    countryCode: varchar(),
    stateCode: varchar(),
    certificateNumber: varchar().notNull(),
    reasonCode: varchar(),
    issuingAuthority: varchar(),
    issuedAt: timestamp(),
    expiresAt: timestamp(),
    verifiedAt: timestamp(),
    /** Whether the company sent it itself; stays true once that customer is erased. */
    submittedByCustomer: boolean().notNull().default(false),
    submittedById: prefixedId(ID_PREFIXES.customer),
    /** When staff were emailed about it. */
    reviewNotifiedAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.companyId),
    index().on(t.companyId, t.status),
    index().on(t.countryCode, t.stateCode),
    index().on(t.submittedById),
    index().on(t.taxExemptionReasonId),
    index().on(t.verifiedById),
  ],
)

export type TaxExemptionCertificate = typeof taxExemptionCertificates.$inferSelect
export type TaxExemptionCertificateId = TaxExemptionCertificate['id']
