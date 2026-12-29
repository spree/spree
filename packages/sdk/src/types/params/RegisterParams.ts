// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CompanyRegistrationParams } from './CompanyRegistrationParams'
import type { CustomFieldEntryParams } from './CustomFieldEntryParams'

export type RegisterParams = {
  email: string
  password: string
  password_confirmation?: string
  first_name?: string
  last_name?: string
  phone?: string
  accepts_email_marketing?: boolean
  /** Write-only key-value metadata. */
  metadata?: Record<string, unknown>
  /**
   * Values for the customer fields shoppers fill in, listed by
   * `GET /store/custom_field_definitions?q[resource_type_eq]=customer`. Each is checked against its
   * field's rules; an unknown key is refused, and a required field cannot be left out at
   * registration or blanked later. Fields not named keep their values.
   */
  custom_fields?: CustomFieldEntryParams[]
  /**
   * Whether the customer ticked the storefront's terms of service box. Recorded as their consent.
   */
  terms_of_service?: boolean
  /**
   * A company to register together with the account, for a single business sign-up form. The
   * customer becomes its Admin. If either is refused, neither is created, and the company's errors
   * are listed under `company.`, such as `company.name`.
   */
  company?: CompanyRegistrationParams
}
