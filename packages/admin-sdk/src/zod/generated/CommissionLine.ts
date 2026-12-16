// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COMMISSION_KINDS, CountryCode, CurrencyCode } from '@spree/sdk-core';
import { CommissionRateSchema } from './CommissionRate';

export const CommissionLineSchema = z.object({
  id: z.string(),
  kind: z.enum(COMMISSION_KINDS),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  taxability_reason: z.string().nullable(),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  state_code: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  rate: z.string(),
  tax_rate: z.string(),
  amount: z.string(),
  tax_amount: z.string(),
  total: z.string(),
  order_id: z.string(),
  seller_id: z.string(),
  line_item_id: z.string().nullable(),
  fulfillment_id: z.string().nullable(),
  commission_rate_id: z.string().nullable(),
  seller_name: z.string().nullable(),
  commission_rate: CommissionRateSchema.optional(),
});

export type CommissionLine = z.infer<typeof CommissionLineSchema>;
