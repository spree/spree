// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const CatalogOrderMinimumSchema = z.object({
  id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  created_at: z.string(),
  updated_at: z.string(),
  amount: z.string(),
});

export type CatalogOrderMinimum = z.infer<typeof CatalogOrderMinimumSchema>;
