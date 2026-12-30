// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const PriceBreakSchema = z.object({
  min_quantity: z.number(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  amount: z.string(),
});

export type PriceBreak = z.infer<typeof PriceBreakSchema>;
