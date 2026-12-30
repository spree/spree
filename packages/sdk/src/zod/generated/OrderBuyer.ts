// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const OrderBuyerSchema = z.object({
  id: z.string(),
  full_name: z.string().nullable(),
});

export type OrderBuyer = z.infer<typeof OrderBuyerSchema>;
