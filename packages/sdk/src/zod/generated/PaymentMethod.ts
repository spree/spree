// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AgentPaymentHandlerSchema } from './AgentPaymentHandler';
import { CustomFieldSchema } from './CustomField';

export const PaymentMethodSchema = z.object({
  id: z.string(),
  name: z.string(),
  description: z.string().nullable(),
  type: z.string(),
  session_required: z.boolean(),
  source_required: z.boolean(),
  public_preferences: z.record(z.string(), z.unknown()),
  agent_payment_handlers: z.array(AgentPaymentHandlerSchema),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type PaymentMethod = z.infer<typeof PaymentMethodSchema>;
