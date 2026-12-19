// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const PriceHistorySchema = z.object({
  id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  amount: z.string().nullable(),
  amount_in_cents: z.number().nullable(),
  display_amount: z.string(),
  recorded_at: z.string(),
});

export type PriceHistory = z.infer<typeof PriceHistorySchema>;
