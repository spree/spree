// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CustomFieldSchema } from './CustomField';
import { ExchangeLineItemSchema } from './ExchangeLineItem';
import { OrderSchema } from './Order';
import { ReturnReasonSchema } from './ReturnReason';

export const ExchangeSchema = z.object({
  id: z.string(),
  number: z.string(),
  status: z.string(),
  cancelable: z.boolean(),
  order_id: z.string().nullable(),
  reason_id: z.string().nullable(),
  price_difference: z.string().nullable(),
  display_price_difference: z.string().nullable(),
  approved_at: z.string().nullable(),
  received_at: z.string().nullable(),
  fulfilled_at: z.string().nullable(),
  canceled_at: z.string().nullable(),
  reason: ReturnReasonSchema.optional(),
  order: OrderSchema.optional(),
  exchange_line_items: z.array(ExchangeLineItemSchema).optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Exchange = z.infer<typeof ExchangeSchema>;
