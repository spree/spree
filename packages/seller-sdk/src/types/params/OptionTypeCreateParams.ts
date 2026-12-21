// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type OptionTypeCreateParams = {
  label: string
  /** Made from the label when left out. Needed when the label has no Latin letters. */
  name?: string
  kind?: 'dropdown' | 'color_swatch' | 'buttons'
}
