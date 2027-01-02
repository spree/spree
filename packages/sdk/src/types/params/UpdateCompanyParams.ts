// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CustomFieldEntryParams } from './CustomFieldEntryParams'

export type UpdateCompanyParams = {
  name?: string
  /**
   * Values for the company fields shoppers fill in, listed by
   * `GET /store/custom_field_definitions?q[resource_type_eq]=company`. Each is checked against its
   * field's rules; an unknown key is refused, and a required field cannot be blanked. Fields not
   * named keep their values.
   */
  custom_fields?: CustomFieldEntryParams[]
}
