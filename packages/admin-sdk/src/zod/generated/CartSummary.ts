// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CART_STATUSES, CurrencyCode, LocaleCode } from '@spree/sdk-core';
import { ChannelSchema } from './Channel';
import { MarketSchema } from './Market';

export const CartSummarySchema = z.object({
  id: z.string(),
  agent_name: z.string().nullable(),
  agent_user_agent: z.string().nullable(),
  agent_profile_url: z.string().nullable(),
  agent_verified: z.boolean(),
  agent_handed_off_at: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]).nullable(),
  po_number: z.string().nullable(),
  total_quantity: z.number(),
  created_at: z.string(),
  updated_at: z.string(),
  channel: ChannelSchema.optional(),
  get market() { return MarketSchema.optional(); },
  email: z.string().nullable(),
  name: z.string().nullable(),
  status: z.enum(CART_STATUSES),
  customer_id: z.string().nullable(),
  total: z.string(),
});

export type CartSummary = z.infer<typeof CartSummarySchema>;
