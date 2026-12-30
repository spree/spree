// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type OrderChangeCreateParams = {
  /** The changes, applied in order. */
  actions: {
    /**
     * `add_item` takes `variant_id` and `quantity`; `update_item` takes `line_item_id` and the new
     * `quantity`; `remove_item` takes `line_item_id`. `add_discount` takes `label` and `value`,
     * with `value_type` and `line_item_id` optional; `update_discount` takes `discount_id` and a
     * new `label` or `amount`; `remove_discount` takes `discount_id`. `add_fee` takes `label` and
     * `amount`, with `fee_kind` and one of `line_item_id` or `fulfillment_id` optional;
     * `update_fee` takes `fee_id` and a new `label`, `amount` or `fee_kind`; `remove_fee` takes
     * `fee_id`. The values listed are the built-in ones; extensions may add more.
     */
    kind: 'add_item' | 'update_item' | 'remove_item' | 'add_discount' | 'update_discount' | 'remove_discount' | 'add_fee' | 'update_fee' | 'remove_fee' | (string & {})
    /**
     * A line item of this order. For `add_discount`, the line the discount applies to; omitted, it
     * is spread across the lines. For `add_fee`, the line the fee is for.
     */
    line_item_id?: string
    /**
     * A fulfillment of this order, for `add_fee`. With no line item or fulfillment, the fee is for
     * the whole order.
     */
    fulfillment_id?: string
    /** A variant of this store, for `add_item`. */
    variant_id?: string
    quantity?: number
    /** A manual discount of this order, for `update_discount` and `remove_discount`. */
    discount_id?: string
    /** A fee of this order, for `update_fee` and `remove_fee`. */
    fee_id?: string
    /**
     * What sort of charge the fee is, for `add_fee` and `update_fee`. A new fee defaults to
     * `surcharge`. The values listed are the built-in ones; extensions may add more.
     */
    fee_kind?: 'surcharge' | 'handling' | 'gift_wrap' | 'cod' | 'payment' | 'duty' | 'exchange' | (string & {})
    /**
     * The discount or fee name, for `add_discount`, `update_discount`, `add_fee` and `update_fee`.
     */
    label?: string
    /**
     * For `add_discount`: an amount in the order currency for a `flat` discount, or a percentage
     * for a `percent` one.
     */
    value?: string
    /** For `add_discount`. Defaults to `flat`. */
    value_type?: 'flat' | 'percent'
    /**
     * In the order currency. For `update_discount`: the row's new amount, zero or less. For
     * `add_fee` and `update_fee`: what the fee charges, zero or more.
     */
    amount?: string
  }[]
  /**
   * Apply the change at once. Omitted or false, it waits as `requested` for a confirm or cancel.
   */
  confirm?: boolean
  metadata?: Record<string, unknown>
}
