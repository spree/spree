// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CLAIM_RESOLUTIONS, CurrencyCode } from '@spree/sdk-core';
import { ClaimLineItemSchema } from './ClaimLineItem';
import { CustomFieldSchema } from './CustomField';
import { ReasonSchema } from './Reason';

export const ClaimSchema = z.object({
  id: z.string(),
  number: z.string(),
  status: z.string(),
  resolution: z.enum(CLAIM_RESOLUTIONS).nullable(),
  order_id: z.string().nullable(),
  reason_id: z.string().nullable(),
  refund_total: z.string(),
  approved_at: z.string().nullable(),
  resolved_at: z.string().nullable(),
  denied_at: z.string().nullable(),
  canceled_at: z.string().nullable(),
  reason: ReasonSchema.optional(),
  claim_line_items: z.array(ClaimLineItemSchema).optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
  memo: z.string().nullable(),
  created_at: z.string(),
  order_number: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
});

export type Claim = z.infer<typeof ClaimSchema>;
