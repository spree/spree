// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { ADMIN_USER_STATUSES } from '@spree/sdk-core';

export const TeamMemberSchema = z.object({
  id: z.string(),
  email: z.string(),
  first_name: z.string().nullable(),
  last_name: z.string().nullable(),
  full_name: z.string().nullable(),
  status: z.enum(ADMIN_USER_STATUSES),
  created_at: z.string(),
  last_active_at: z.string().nullable(),
  avatar_url: z.string().nullable(),
});

export type TeamMember = z.infer<typeof TeamMemberSchema>;
