// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';

export const StoreCreditSchema = z.object({
  id: z.string(),
  amount: z.string().nullable(),
  amount_used: z.string().nullable(),
  amount_remaining: z.string().nullable(),
  display_amount: z.string().nullable(),
  display_amount_used: z.string().nullable(),
  display_amount_remaining: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type StoreCredit = z.infer<typeof StoreCreditSchema>;
