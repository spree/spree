// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const PriceListProductSchema = z.object({
  price_list_id: z.string(),
  product_id: z.string(),
});

export type PriceListProduct = z.infer<typeof PriceListProductSchema>;
