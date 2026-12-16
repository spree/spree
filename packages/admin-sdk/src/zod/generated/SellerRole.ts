// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const SellerRoleSchema = z.object({
  id: z.string(),
  name: z.string(),
  description: z.string().nullable(),
  all_permissions: z.boolean(),
  owner: z.boolean(),
  created_at: z.string(),
  updated_at: z.string(),
  permissions: z.array(z.string()),
  unlinked_sellers_count: z.number(),
});

export type SellerRole = z.infer<typeof SellerRoleSchema>;
