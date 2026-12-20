// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const CompanyRoleSchema = z.object({
  id: z.string(),
  name: z.string(),
  built_in: z.boolean(),
  permissions: z.array(z.string()),
  created_at: z.string(),
  updated_at: z.string(),
});

export type CompanyRole = z.infer<typeof CompanyRoleSchema>;
