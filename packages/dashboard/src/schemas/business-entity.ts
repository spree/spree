import type { BusinessEntityCreateParams, BusinessEntityUpdateParams } from '@spree/admin-sdk'
import { CONSUMER_DOCUMENTS } from '@spree/core'
import { blankToNull, countryCodeSchema } from '@spree/dashboard-core'
import { requiredMessage } from '@spree/dashboard-ui'
import i18n from 'i18next'
import { z } from 'zod/v4'
import { taxIdentifierFormSchema } from './company'

/** The counter every number format must hold. */
export const NUMBER_TOKEN = '{number}'

const numberFormat = z
  .string()
  .trim()
  .refine((value) => value.includes(NUMBER_TOKEN), {
    error: () => i18n.t('admin.business_entities.errors.number_format_invalid'),
  })

/** A tax number as the server stores it: no spaces, upper case. */
export function taxNumberKey(kind: string, value: string): string {
  return `${kind.trim()}:${value.replace(/\s+/g, '').toUpperCase()}`
}

// The registered address. Nobody is named on it, and the company line is the
// entity's own legal name.
const addressSchema = z.object({
  address1: z.string(),
  address2: z.string(),
  city: z.string(),
  postal_code: z.string(),
  country_code: countryCodeSchema,
  state_code: z.string(),
  phone: z.string(),
})

/** The system an entity's Avalara company code is recorded under in `external_references`. */
export const AVALARA_SYSTEM = 'avalara'

export type BusinessEntityAddressValues = z.infer<typeof addressSchema>

export const businessEntityFormSchema = z.object({
  name: z
    .string()
    .trim()
    .min(1, { error: requiredMessage('business_entity.name') }),
  registration_number: z.string(),
  default: z.boolean(),
  invoice_number_format: numberFormat,
  receipt_number_format: numberFormat,
  credit_note_number_format: numberFormat,
  consumer_document: z.enum(CONSUMER_DOCUMENTS),
  invoice_title: z.string().trim().max(60),
  invoice_footer: z.string().trim().max(1000),
  address: addressSchema.nullable(),
  // Of the ids other systems know the company by, the form edits one.
  external_references: z.object({ [AVALARA_SYSTEM]: z.string().trim() }),
  // The server knows which kinds an entity may hold once per country (EU VAT)
  // and which once only, so only the same number twice is refused here.
  tax_identifiers: z.array(taxIdentifierFormSchema).superRefine((rows, ctx) => {
    const keys = rows.map((row) => taxNumberKey(row.kind, row.value))
    keys.forEach((key, index) => {
      if (keys.indexOf(key) !== index) {
        ctx.addIssue({
          code: 'custom',
          path: [index, 'value'],
          message: i18n.t('admin.business_entities.errors.tax_number_taken'),
        })
      }
    })
  }),
})

export type BusinessEntityFormValues = z.infer<typeof businessEntityFormSchema>

export const BUSINESS_ENTITY_DEFAULTS: BusinessEntityFormValues = {
  name: '',
  registration_number: '',
  default: false,
  invoice_number_format: 'INV-{year}-{number}',
  receipt_number_format: 'REC-{year}-{number}',
  credit_note_number_format: 'CN-{year}-{number}',
  consumer_document: 'receipt',
  invoice_title: '',
  invoice_footer: '',
  address: null,
  external_references: { [AVALARA_SYSTEM]: '' },
  tax_identifiers: [],
}

/** Everything but the address and the external references, which are sent only when edited. */
export function businessEntityValuesToParams(
  values: BusinessEntityFormValues,
): BusinessEntityCreateParams & BusinessEntityUpdateParams {
  return {
    name: values.name,
    registration_number: blankToNull(values.registration_number),
    default: values.default,
    invoice_number_format: values.invoice_number_format,
    receipt_number_format: values.receipt_number_format,
    credit_note_number_format: values.credit_note_number_format,
    consumer_document: values.consumer_document,
    invoice_title: blankToNull(values.invoice_title),
    invoice_footer: blankToNull(values.invoice_footer),
    tax_identifiers: values.tax_identifiers.map((row) => ({
      kind: row.kind.trim(),
      value: row.value.trim(),
    })),
  }
}
