// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { VariantSchema } from './Variant';

export const OrderChangeActionSchema = z.object({
  id: z.string(),
  kind: z.string(),
  quantity: z.number().nullable(),
  label: z.string().nullable(),
  value_type: z.string().nullable(),
  fee_kind: z.string().nullable(),
  metadata: z.record(z.string(), z.unknown()),
  created_at: z.string(),
  updated_at: z.string(),
  value: z.string().nullable(),
  amount: z.string().nullable(),
  line_item_id: z.string().nullable(),
  variant_id: z.string().nullable(),
  discount_id: z.string().nullable(),
  fee_id: z.string().nullable(),
  fulfillment_id: z.string().nullable(),
  delivery_method_id: z.string().nullable(),
  get variant() { return VariantSchema.optional(); },
});

export type OrderChangeAction = z.infer<typeof OrderChangeActionSchema>;
