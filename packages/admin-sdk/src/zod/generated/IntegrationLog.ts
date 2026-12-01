// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const IntegrationLogSchema = z.object({
  id: z.string(),
  operation: z.string(),
  status: z.number().nullable(),
  error: z.string().nullable(),
  duration_ms: z.number(),
  created_at: z.string(),
  request: z.unknown().optional(),
  response: z.unknown().optional(),
});

export type IntegrationLog = z.infer<typeof IntegrationLogSchema>;
