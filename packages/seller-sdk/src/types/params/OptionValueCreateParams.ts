// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type OptionValueCreateParams = {
  label: string
  /** Made from the label when left out. Needed when the label has no Latin letters. */
  name?: string
  /** Hex color. Only meaningful when the option type's `kind` is `color_swatch`. */
  color_code?: string
}
