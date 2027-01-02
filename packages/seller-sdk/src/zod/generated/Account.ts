// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { ADMIN_USER_STATUSES, LocaleCode } from '@spree/sdk-core';

export const AccountSchema = z.object({
  id: z.string(),
  email: z.string(),
  first_name: z.string().nullable(),
  last_name: z.string().nullable(),
  full_name: z.string().nullable(),
  status: z.enum(ADMIN_USER_STATUSES),
  created_at: z.string(),
  last_active_at: z.string().nullable(),
  avatar_url: z.string().nullable(),
  selected_locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]).nullable(),
});

export type Account = z.infer<typeof AccountSchema>;
