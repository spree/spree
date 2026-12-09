// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const PriceListPriceSchema = z.object({
  price_list_id: z.string(),
  catalog_id: z.string().nullable(),
  product_id: z.string(),
  variant_id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  min_quantity: z.number().nullable(),
  amount: z.string().nullable(),
  previous_amount: z.string().nullable(),
});

export type PriceListPrice = z.infer<typeof PriceListPriceSchema>;
