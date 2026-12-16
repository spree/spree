// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const PriceSchema = z.object({
  id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]).nullable(),
  amount: z.string().nullable(),
  compare_at_amount: z.string().nullable(),
  price_list_id: z.string().nullable(),
});

export type Price = z.infer<typeof PriceSchema>;
