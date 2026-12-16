// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type ImportCompleteMappingParams = {
  /**
   * For `orders` imports: each payment provider the file names, mapped to the id of a payment
   * method of the store, or to `record_only`. Every provider in `payment_gateway_values` needs a
   * decision before processing starts.
   */
  payment_gateways?: Record<string, unknown>
  /**
   * For `orders` imports: the channel an order gets when its row names none. Defaults to the store
   * default channel.
   */
  channel_id?: string
  /**
   * For `orders` imports: the market an order gets when its row names none. Defaults to the store
   * default market.
   */
  market_id?: string
  /**
   * Column assignments to apply before processing starts. Omit to accept the ones assigned on
   * create.
   */
  mappings?: {
    /** A schema field name from the import's `schema_fields`. */
    schema_field: string
    /** The CSV header to read the field from; null unmaps the field. */
    file_column?: string | null
  }[]
}
