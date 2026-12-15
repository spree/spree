// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ImportCreateParams = {
  /**
   * Which dataset to import, as its shorthand: `products`, `customers`, `product_translations`,
   * `price_list_prices`, `purchase_orders`, or a type an extension registers.
   */
  type: string
  /** The `signed_id` of the uploaded CSV, from `files.upload()` with `visibility: "private"`. */
  attachment_signed_id: string
  /** CSV column separator. Defaults to a comma. */
  delimiter?: ',' | ';' | '|' | '	'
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
  /**
   * Absolute URL of your admin imports view; the import-done email links back to it with
   * `?import=<id>` appended. Only honored when it matches one of the store's allowed origins.
   */
  results_url?: string
  /**
   * For `price_list_prices` imports: the price list the rows are merged into. Must belong to the
   * current store; other types ignore it.
   */
  price_list_id?: string
}
