// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const AgentPaymentHandlerSchema = z.object({
  name: z.string(),
  id: z.string(),
  version: z.string(),
  spec: z.string().nullable(),
  schema: z.string().nullable(),
  config: z.record(z.string(), z.unknown()),
  instruments: z.array(z.object({ type: z.string(), config: z.record(z.string(), z.unknown()).optional(), constraints: z.record(z.string(), z.unknown()).optional() })),
});

export type AgentPaymentHandler = z.infer<typeof AgentPaymentHandlerSchema>;
