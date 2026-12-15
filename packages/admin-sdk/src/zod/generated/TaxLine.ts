// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode } from '@spree/sdk-core';

export const TaxLineSchema = z.object({
  id: z.string(),
  label: z.string(),
  included: z.boolean(),
  credit: z.boolean(),
  rate: z.string().nullable(),
  tax_rate_id: z.string().nullable(),
  line_item_id: z.string().nullable(),
  fulfillment_id: z.string().nullable(),
  fee_id: z.string().nullable(),
  return_line_item_id: z.string().nullable(),
  claim_line_item_id: z.string().nullable(),
  exchange_line_item_id: z.string().nullable(),
  return_delivery_line_id: z.string().nullable(),
  amount: z.string(),
  provider_id: z.string().nullable(),
  metadata: z.record(z.string(), z.unknown()).nullable(),
  taxability_reason: z.string().nullable(),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  state_code: z.string().nullable(),
  data: z.record(z.string(), z.unknown()).nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  original_tax_line_id: z.string().nullable(),
});

export type TaxLine = z.infer<typeof TaxLineSchema>;
