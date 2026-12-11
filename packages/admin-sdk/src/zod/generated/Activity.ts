// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { ActorSchema } from './Actor';
import { OrderChangeSchema } from './OrderChange';

export const ActivitySchema = z.object({
  id: z.string(),
  kind: z.string(),
  category: z.string(),
  body: z.string().nullable(),
  created_at: z.string(),
  edited_at: z.string().nullable(),
  editable_until: z.string().nullable(),
  details: z.record(z.string(), z.unknown()).nullable(),
  subject_type: z.string(),
  subject_id: z.string(),
  order_change_id: z.string().nullable(),
  actor_id: z.string().nullable(),
  actor_type: z.string().nullable(),
  actor: ActorSchema.nullable().optional(),
  order_change: OrderChangeSchema.nullable().optional(),
});

export type Activity = z.infer<typeof ActivitySchema>;
