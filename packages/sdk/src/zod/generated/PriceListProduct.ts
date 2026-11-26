// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const PriceListProductSchema = z.object({
  price_list_id: z.string().nullable(),
  product_id: z.string().nullable(),
});

export type PriceListProduct = z.infer<typeof PriceListProductSchema>;
