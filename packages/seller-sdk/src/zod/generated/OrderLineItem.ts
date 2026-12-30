// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';

export const OrderLineItemSchema = z.object({
  id: z.string(),
  name: z.string(),
  options_text: z.string().nullable(),
  quantity: z.number(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  returnable: z.boolean(),
  price: z.string().nullable(),
  discounted_amount: z.string().nullable(),
  additional_tax_total: z.string().nullable(),
  total: z.string().nullable(),
  variant_id: z.string().nullable(),
  product_id: z.string().nullable(),
  sku: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type OrderLineItem = z.infer<typeof OrderLineItemSchema>;
