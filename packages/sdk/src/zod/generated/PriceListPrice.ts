// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const PriceListPriceSchema = z.object({
  price_list_id: z.string(),
  catalog_id: z.string().nullable(),
  product_id: z.string(),
  variant_id: z.string(),
  currency: z.string(),
  min_quantity: z.number().nullable(),
  amount: z.string().nullable(),
  previous_amount: z.string().nullable(),
});

export type PriceListPrice = z.infer<typeof PriceListPriceSchema>;
