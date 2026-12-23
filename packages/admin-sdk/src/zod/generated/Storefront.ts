// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const StorefrontSchema = z.object({
  storefront_url: z.string().nullable(),
  status: z.string(),
  key_id: z.string().nullable(),
  secret_key: z.string().nullable(),
  checked_at: z.string().nullable(),
  sync_error: z.string().nullable(),
});

export type Storefront = z.infer<typeof StorefrontSchema>;
