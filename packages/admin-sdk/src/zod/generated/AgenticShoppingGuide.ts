// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AgenticShoppingPaymentMethodSchema } from './AgenticShoppingPaymentMethod';
import { AgenticShoppingStepSchema } from './AgenticShoppingStep';

export const AgenticShoppingGuideSchema = z.object({
  agent_address: z.string().nullable(),
  checked_at: z.string().nullable(),
  steps: z.array(AgenticShoppingStepSchema),
  payment_methods: z.array(AgenticShoppingPaymentMethodSchema),
});

export type AgenticShoppingGuide = z.infer<typeof AgenticShoppingGuideSchema>;
