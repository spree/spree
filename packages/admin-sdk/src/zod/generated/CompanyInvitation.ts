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
  get company() { return CompanySchema.optional(); },
  accepted_at: z.string().nullable(),
  revoked_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
});

export type CompanyInvitation = z.infer<typeof CompanyInvitationSchema>;
