// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const ProductFilterPriceRangeSchema = z.object({
  id: z.string(),
  type: z.literal('price_range'),
  min: z.string(),
  max: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
});

export type ProductFilterPriceRange = z.infer<typeof ProductFilterPriceRangeSchema>;
