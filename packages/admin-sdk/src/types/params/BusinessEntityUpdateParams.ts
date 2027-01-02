// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

import type { BusinessEntityAddressParams } from './BusinessEntityAddressParams'
import type { BusinessEntityTaxIdentifierParams } from './BusinessEntityTaxIdentifierParams'

export type BusinessEntityUpdateParams = {
  /**
   * Identities the record has in external systems, keyed by system: the same
   * `{ system: external_id }` map the Admin API renders, so what you read can be sent straight
   * back. Systems you do not name keep the reference they have. A list of `{ system, external_id }`
   * entries is accepted too.
   */
  external_references?: Record<string, unknown>
  /** The legal name printed on invoices. */
  name?: string
  registration_number?: string | null
  /**
   * The entity of every market that names none. A store's first entity is its default; setting true
   * on another demotes the previous one.
   */
  default?: boolean
  /**
   * Tokens: `{year}`, `{month}` and `{number}`, which is required. The tokens used decide when the
   * numbering restarts.
   */
  invoice_number_format?: string
  /**
   * Tokens: `{year}`, `{month}` and `{number}`, which is required. The tokens used decide when the
   * numbering restarts.
   */
  receipt_number_format?: string
  /**
   * Tokens: `{year}`, `{month}` and `{number}`, which is required. The tokens used decide when the
   * numbering restarts.
   */
  credit_note_number_format?: string
  /**
   * What a buyer without a company or tax number gets when the document is issued automatically or
   * without a kind: `receipt`, `invoice`, or `none`. Business buyers always get an invoice.
   */
  consumer_document?: 'receipt' | 'invoice' | 'none'
  /** What an invoice is called at its head, up to 60 characters. Blank prints "Invoice". */
  invoice_title?: string | null
  /**
   * Text printed at the foot of every invoice, receipt and credit note, up to 1000 characters: bank
   * details, payment terms, the registry that holds the company.
   */
  invoice_footer?: string | null
  /** The entity's registered address, written inline. No personal name is needed. */
  address?: BusinessEntityAddressParams
  /**
   * The entity's tax registrations. The list replaces the stored one. It holds one number per kind,
   * except that a company registered for VAT in several EU countries sends one `eu_vat` number per
   * country. An invoice prints the number of the country its goods ship from.
   */
  tax_identifiers?: BusinessEntityTaxIdentifierParams[]
  metadata?: Record<string, unknown>
}
