// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { LocaleCode } from '@spree/sdk-core';

export const AccountSchema = z.object({
  id: z.string(),
  email: z.string(),
  first_name: z.string().nullable(),
  last_name: z.string().nullable(),
  full_name: z.string().nullable(),
  created_at: z.string(),
  avatar_url: z.string().nullable(),
  selected_locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]).nullable(),
});

export type Account = z.infer<typeof AccountSchema>;
