// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const SellerRoleUnlinkedSellerSchema = z.object({
  id: z.string(),
  name: z.string(),
  gained_permissions: z.array(z.string()),
});

export type SellerRoleUnlinkedSeller = z.infer<typeof SellerRoleUnlinkedSellerSchema>;
