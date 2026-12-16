// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const EmailGiftCardSchema = z.object({
  id: z.string(),
  code: z.string(),
  status: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  amount: z.string().nullable(),
  amount_used: z.string().nullable(),
  amount_authorized: z.string().nullable(),
  amount_remaining: z.string().nullable(),
  expires_at: z.string().nullable(),
  redeemed_at: z.string().nullable(),
  expired: z.boolean(),
  active: z.boolean(),
});

export type EmailGiftCard = z.infer<typeof EmailGiftCardSchema>;
