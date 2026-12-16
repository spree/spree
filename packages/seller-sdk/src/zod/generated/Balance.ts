// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const BalanceSchema = z.object({
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  settlement_currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  converted: z.boolean(),
  earned: z.string(),
  pending: z.string(),
  payable: z.string(),
  paid: z.string(),
  balance: z.string(),
});

export type Balance = z.infer<typeof BalanceSchema>;
