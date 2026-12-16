// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ImportCreateParams = {
  type: 'products'
  /** The `signed_id` of the uploaded CSV, from `POST /files` with `visibility: 'private'`. */
  attachment_signed_id: string
  /** CSV column separator. Defaults to a comma. */
  delimiter?: string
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
  /**
   * Absolute URL of the panel's imports view; the import-done email links back to it. Honored only
   * when it matches one of the store's allowed origins.
   */
  results_url?: string
}
