// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';
import { EmailCustomFieldSchema } from './EmailCustomField';
import { EmailGiftCardRecipientSchema } from './EmailGiftCardRecipient';
import { EmailOptionValueSchema } from './EmailOptionValue';

export const EmailLineItemSchema = z.object({
  id: z.string(),
  variant_id: z.string(),
  seller_id: z.string().nullable(),
  preorder: z.boolean(),
  preorder_ships_at: z.string().nullable(),
  pricing_access: z.string().nullable(),
  quantity: z.number(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  name: z.string(),
  slug: z.string(),
  options_text: z.string(),
  gift_card: z.boolean(),
  price: z.string().nullable(),
  total: z.string().nullable(),
  adjustment_total: z.string().nullable(),
  additional_tax_total: z.string().nullable(),
  included_tax_total: z.string().nullable(),
  discount_total: z.string().nullable(),
  pre_tax_amount: z.string().nullable(),
  discounted_amount: z.string().nullable(),
  compare_at_amount: z.string().nullable(),
  option_values: z.array(EmailOptionValueSchema),
  recipient: EmailGiftCardRecipientSchema.nullable(),
  custom_fields: z.array(EmailCustomFieldSchema),
  url: z.string().nullable(),
  image_url: z.string().nullable(),
  sku: z.string().nullable(),
  amount: z.string(),
});

export type EmailLineItem = z.infer<typeof EmailLineItemSchema>;
