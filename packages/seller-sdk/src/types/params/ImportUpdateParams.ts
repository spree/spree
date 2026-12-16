// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ImportUpdateParams = {
  /**
   * The platform export the file came from, from `GET /imports/presets`. Changing it while the
   * import is in `mapping` guesses the column mapping again; an empty value clears it.
   */
  preset?: string | null
  /**
   * Values the file cannot carry, such as the currency of a products file, by option name. The
   * options an import takes are in its `available_options`.
   */
  options?: Record<string, unknown>
  /**
   * When false, a row matching a product that already exists is skipped instead of updating it.
   * Defaults to true.
   */
  update_existing?: boolean
  /** Column assignments to save without starting the import. The file scan runs again with them. */
  mappings?: {
    /** Canonical schema field name. */
    schema_field: string
    /** CSV header to read the field from; `null` unmaps the field. */
    file_column?: string | null
  }[]
}
