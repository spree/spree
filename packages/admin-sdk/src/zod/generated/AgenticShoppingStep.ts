// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AGENTIC_SHOPPING_STATUSES } from '@spree/sdk-core';
import { AgentPaymentRequirementSchema } from './AgentPaymentRequirement';

export const AgenticShoppingStepSchema = z.object({
  key: z.string(),
  status: z.enum(AGENTIC_SHOPPING_STATUSES),
  requirements: z.array(AgentPaymentRequirementSchema),
});

export type AgenticShoppingStep = z.infer<typeof AgenticShoppingStepSchema>;
