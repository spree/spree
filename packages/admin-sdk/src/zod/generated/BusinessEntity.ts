// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CONSUMER_DOCUMENTS } from '@spree/sdk-core';
import { AddressSchema } from './Address';
import { TaxIdentifierSchema } from './TaxIdentifier';

export const BusinessEntitySchema = z.object({
  id: z.string(),
  external_references: z.record(z.string(), z.string()),
  name: z.string(),
  registration_number: z.string().nullable(),
  default: z.boolean(),
  invoice_number_format: z.string(),
  receipt_number_format: z.string(),
  credit_note_number_format: z.string(),
  consumer_document: z.enum(CONSUMER_DOCUMENTS),
  invoice_title: z.string().nullable(),
  invoice_footer: z.string().nullable(),
  metadata: z.record(z.string(), z.unknown()).nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  tax_identifiers: z.array(TaxIdentifierSchema),
  address: AddressSchema.optional(),
});

export type BusinessEntity = z.infer<typeof BusinessEntitySchema>;
