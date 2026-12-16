// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const PriceHistorySchema = z.object({
  id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  amount: z.string().nullable(),
  recorded_at: z.string(),
  variant_id: z.string(),
  price_id: z.string(),
  compare_at_amount: z.string().nullable(),
  created_at: z.string(),
});

export type PriceHistory = z.infer<typeof PriceHistorySchema>;
