// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AGENTIC_SHOPPING_STATUSES } from '@spree/sdk-core';
import { AgentPaymentRequirementSchema } from './AgentPaymentRequirement';

export const AgenticShoppingPaymentMethodSchema = z.object({
  id: z.string(),
  name: z.string(),
  type: z.string(),
  status: z.enum(AGENTIC_SHOPPING_STATUSES),
  agent_payments_supported: z.boolean(),
  agent_payments_enabled: z.boolean(),
  requirements: z.array(AgentPaymentRequirementSchema),
});

export type AgenticShoppingPaymentMethod = z.infer<typeof AgenticShoppingPaymentMethodSchema>;
