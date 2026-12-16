// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const SavedCardSyncSchema = z.object({
  id: z.string(),
  unmatched_customers: z.array(z.object({ email: z.string().nullable(), profile_id: z.string(), reason: z.string() })),
  status: z.string(),
  matched_customers_count: z.number(),
  linked_cards_count: z.number(),
  skipped_cards_count: z.number(),
  unmatched_customers_count: z.number(),
  error_message: z.string().nullable(),
  since: z.string().nullable(),
  started_at: z.string().nullable(),
  completed_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  payment_method_id: z.string(),
});

export type SavedCardSync = z.infer<typeof SavedCardSyncSchema>;
