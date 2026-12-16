// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { LocaleCode } from '@spree/sdk-core';

export const LocaleSchema = z.object({
  code: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]),
  name: z.string(),
  default: z.boolean(),
  rtl: z.boolean(),
});

export type Locale = z.infer<typeof LocaleSchema>;
