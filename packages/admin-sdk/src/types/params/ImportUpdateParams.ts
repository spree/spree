// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ImportUpdateParams = {
  /**
   * The platform export the file came from, from `GET /imports/presets`. Left out on create, it is
   * detected from the file's headers. Changing it while the import is in `mapping` guesses the
   * column mapping again; an empty value clears it.
   */
  preset?: string | null
  /**
   * Values the file cannot carry, such as the currency of a products file, by option name. The
   * options an import takes are in its `available_options`.
   */
  options?: Record<string, unknown>
  /**
   * When true, the records the import writes publish no events, so no webhooks fire and no
   * integration syncs them. Starts true for an import with a preset (a migration), false otherwise.
   */
  skip_events?: boolean
  /**
   * When false, a row matching a record that already exists is skipped instead of updating it.
   * Defaults to true.
   */
  update_existing?: boolean
  /** Column assignments to save without starting the import. The file scan runs again with them. */
  mappings?: {
    /** A schema field name from the import's `schema_fields`. */
    schema_field: string
    /** The CSV header to read the field from; null unmaps the field. */
    file_column?: string | null
  }[]
}
