// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { VariantSchema } from './Variant';

export const ExchangeLineItemSchema = z.object({
  id: z.string(),
  quantity: z.number(),
  received_quantity: z.number(),
  resellable_quantity: z.number(),
  resellable: z.boolean(),
  original_price: z.string(),
  new_variant_price: z.string(),
  price_difference: z.string(),
  original_tax_total: z.string(),
  new_tax_total: z.string(),
  original_variant_id: z.string().nullable(),
  new_variant_id: z.string().nullable(),
  line_item_id: z.string().nullable(),
  fulfillment_item_id: z.string().nullable(),
  get original_variant() { return VariantSchema.optional(); },
  get new_variant() { return VariantSchema.optional(); },
  name: z.string().nullable(),
  new_variant_name: z.string().nullable(),
});

export type ExchangeLineItem = z.infer<typeof ExchangeLineItemSchema>;
