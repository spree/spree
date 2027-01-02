// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const AgentPaymentTestResultSchema = z.object({
  succeeded: z.boolean(),
  error_message: z.string().nullable(),
});

export type AgentPaymentTestResult = z.infer<typeof AgentPaymentTestResultSchema>;
