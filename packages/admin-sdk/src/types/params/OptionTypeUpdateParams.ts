// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { OptionValueParams } from './OptionValueParams'

export type OptionTypeUpdateParams = {
  /** Made from the label when left out of a create. Left out of an update, the name is kept. */
  name?: string
  label?: string
  position?: number
  filterable?: boolean
  kind?: 'dropdown' | 'color_swatch' | 'buttons'
  /**
   * Inline option values. Values left out of the list on update are destroyed, so send the full set
   * every time. A value a variant uses cannot be left out: rename it instead. To add one value, use
   * `POST /option_types/{option_type_id}/option_values`, which keeps values added since you loaded
   * the list.
   */
  option_values?: OptionValueParams[]
}
