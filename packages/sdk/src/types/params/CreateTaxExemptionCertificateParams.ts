// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CountryCode } from '../generated'

export type CreateTaxExemptionCertificateParams = {
  certificate_number: string
  /** One of the reasons listed by `GET /store/tax_exemption_reasons`. */
  tax_exemption_reason_id: string
  issuing_authority?: string | null
  issued_at?: string | null
  /** A date alone holds through the end of that day in the store's time zone. */
  expires_at?: string | null
  /** Where the certificate holds. Omit it and `state_code` for one valid everywhere. */
  country_code?: CountryCode | null
  state_code?: string | null
  /**
   * A `signed_id` from this company's `upload` endpoint. PDF, JPEG, PNG, HEIC or WebP, up to 10 MB.
   */
  document_signed_id?: string | null
}
