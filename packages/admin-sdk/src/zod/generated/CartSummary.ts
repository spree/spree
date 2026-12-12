// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CART_STATUSES, CurrencyCode } from '@spree/sdk-core';

export const CartSummarySchema = z.object({
  id: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  total_quantity: z.number(),
  created_at: z.string(),
  updated_at: z.string(),
  email: z.string().nullable(),
  name: z.string().nullable(),
  status: z.enum(CART_STATUSES),
  customer_id: z.string().nullable(),
  total: z.string(),
});

export type CartSummary = z.infer<typeof CartSummarySchema>;
