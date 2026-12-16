// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COMPANY_INVITATION_STATUSES } from '@spree/sdk-core';
import { CompanySchema } from './Company';
import { CompanyRoleSchema } from './CompanyRole';

export const CompanyInvitationSchema = z.object({
  id: z.string(),
  email: z.string(),
  expires_at: z.string().nullable(),
  company_id: z.string(),
  role_id: z.string(),
  status: z.enum(COMPANY_INVITATION_STATUSES),
  role: CompanyRoleSchema,
  company: CompanySchema.optional(),
  company_name: z.string().optional(),
  store_name: z.string().optional(),
});

export type CompanyInvitation = z.infer<typeof CompanyInvitationSchema>;
