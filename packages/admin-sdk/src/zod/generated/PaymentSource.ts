// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CustomFieldSchema } from './CustomField';
import { PaymentMethodSchema } from './PaymentMethod';

export const PaymentSourceSchema = z.object({
  id: z.string(),
  gateway_payment_profile_id: z.string().nullable(),
  type: z.string(),
  display_name: z.string(),
  custom_fields: z.array(CustomFieldSchema).optional(),
  metadata: z.record(z.string(), z.unknown()),
  created_at: z.string(),
  updated_at: z.string(),
  payment_method_id: z.string().nullable(),
  payment_method: PaymentMethodSchema.optional(),
});

export type PaymentSource = z.infer<typeof PaymentSourceSchema>;
