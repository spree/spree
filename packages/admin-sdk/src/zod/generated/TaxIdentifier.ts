// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode, TAX_IDENTIFIER_SOURCES, TAX_IDENTIFIER_VALIDATION_STATUSES } from '@spree/sdk-core';

export const TaxIdentifierSchema = z.object({
  id: z.string(),
  kind: z.string(),
  value: z.string(),
  validation_status: z.enum(TAX_IDENTIFIER_VALIDATION_STATUSES).nullable(),
  validation_evidence: z.record(z.string(), z.unknown()).nullable(),
  source: z.enum(TAX_IDENTIFIER_SOURCES).nullable(),
  validated_at: z.string().nullable(),
  customer_changed_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  validatable: z.boolean(),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  customer_id: z.string().nullable(),
  cart_id: z.string().nullable(),
  order_id: z.string().nullable(),
});

export type TaxIdentifier = z.infer<typeof TaxIdentifierSchema>;
