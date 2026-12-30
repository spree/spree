// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldEntryParams } from './CustomFieldEntryParams'

export type CompanyRegistrationParams = {
  name: string
  /** Free-form answers from the merchant's registration form, stored on the company. */
  registration?: Record<string, unknown>
  /**
   * Values for the company fields shoppers fill in, listed by
   * `GET /store/custom_field_definitions?q[resource_type_eq]=company`. Each is checked against its
   * field's rules; an unknown key is refused, and a required field cannot be left out.
   */
  custom_fields?: CustomFieldEntryParams[]
}
