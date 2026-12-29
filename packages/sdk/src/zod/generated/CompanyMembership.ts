// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CompanySchema } from './Company';
import { CompanyRoleSchema } from './CompanyRole';

export const CompanyMembershipSchema = z.object({
  id: z.string(),
  company_id: z.string(),
  customer_id: z.string(),
  role_id: z.string(),
  email: z.string().nullable(),
  full_name: z.string().nullable(),
  role: CompanyRoleSchema,
  company: CompanySchema.optional(),
});

export type CompanyMembership = z.infer<typeof CompanyMembershipSchema>;
