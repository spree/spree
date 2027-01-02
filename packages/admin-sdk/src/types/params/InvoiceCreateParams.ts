// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { CurrencyCode } from '../generated'

export type InvoiceCreateParams = {
  /** A credit note corrects an earlier invoice or receipt and carries negative totals. */
  kind: 'invoice' | 'receipt' | 'credit_note'
  /**
   * The number the issuing system gave it. Unique per issuer and kind; never Spree's order number.
   */
  number: string
  /** Defaults to today. */
  issued_on?: string
  /** When the goods or service were supplied. Defaults to the day the order was placed. */
  supplied_on?: string | null
  /** Defaults to the order's or payout's currency. */
  currency?: CurrencyCode
  /**
   * Gross total. Zero or more, or zero or less for a credit note. An invoice or receipt on an order
   * defaults to the order's total; a credit note and a commission invoice must state it.
   */
  total?: string
  /** Defaults with `total`, from the order. */
  net_total?: string | null
  /** Defaults with `total`, from the order. */
  tax_total?: string | null
  /** The invoice a credit note corrects, on the same order or payout. */
  original_invoice_id?: string | null
  /**
   * Identities the record has in external systems, keyed by system: the same
   * `{ system: external_id }` map the Admin API renders, so what you read can be sent straight
   * back. Systems you do not name keep the reference they have. A list of `{ system, external_id }`
   * entries is accepted too.
   */
  external_references?: Record<string, unknown>
  /** A PDF's `signed_id` from `files.upload()` with `visibility: 'private'`. */
  file_signed_id: string
  metadata?: Record<string, unknown>
}
