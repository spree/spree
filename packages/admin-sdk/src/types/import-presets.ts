/**
 * An option an import takes, from its type or its preset, such as the
 * currency of a products file. Same shape as an import's `available_options`.
 *
 * Hand-written: `GET /imports/presets` describes registered presets rather
 * than a serialized record.
 */
export interface ImportOption {
  name: string
  /** `string`, `boolean`, `currency` or `select`. */
  type: string
  required: boolean
  label: string
  help: string | null
  /** For a `select` option, the values it accepts. */
  choices: Array<{ value: string; label: string }> | null
  default: string | null
  value: string | null
}

/** A platform export an import type recognises, such as a Shopify products export. */
export interface ImportPreset {
  /** What `preset` takes on an import, e.g. `shopify`. */
  key: string
  /** e.g. `Shopify`. */
  label: string
  options: ImportOption[]
}
