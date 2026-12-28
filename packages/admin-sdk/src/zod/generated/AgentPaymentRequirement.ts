// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AGENT_PAYMENT_REQUIREMENT_STATES } from '@spree/sdk-core';

export const AgentPaymentRequirementSchema = z.object({
  code: z.string(),
  status: z.enum(AGENT_PAYMENT_REQUIREMENT_STATES),
  message: z.string(),
  url: z.string().nullable(),
});

export type AgentPaymentRequirement = z.infer<typeof AgentPaymentRequirementSchema>;
