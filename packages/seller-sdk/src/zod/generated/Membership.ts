// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const MembershipSchema = z.object({
  id: z.string(),
  name: z.string(),
  slug: z.string(),
  status: z.string(),
  timezone: z.string().nullable(),
  sellable: z.boolean(),
  owner: z.boolean(),
  logo_url: z.string().nullable(),
  square_logo_url: z.string().nullable(),
  default_currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  supported_currencies: z.array(z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]])),
});

export type Membership = z.infer<typeof MembershipSchema>;
