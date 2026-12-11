// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type InvoiceGenerateParams = {
  /**
   * Defaults to an invoice for a business buyer or an open invoice request, otherwise a receipt.
   */
  kind?: 'invoice' | 'receipt' | 'credit_note'
  /**
   * The gross amount the credit note credits on the invoice. Defaults to what is left to credit on
   * it.
   */
  amount?: string
  /**
   * The invoice or receipt a credit note corrects. Defaults to the order's invoice, or its receipt.
   */
  original_invoice_id?: string | null
}
