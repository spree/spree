// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode, ORDER_FULFILLMENT_STATUSES, ORDER_PAYMENT_STATUSES } from '@spree/sdk-core';
import { EmailAddressSchema } from './EmailAddress';
import { EmailAmountLineSchema } from './EmailAmountLine';
import { EmailCustomFieldSchema } from './EmailCustomField';
import { EmailFulfillmentGroupSchema } from './EmailFulfillmentGroup';
import { EmailLineItemSchema } from './EmailLineItem';
import { EmailPaymentSchema } from './EmailPayment';

export const EmailOrderGroupSchema = z.object({
  id: z.string(),
  number: z.string(),
  email: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  item_total: z.string().nullable(),
  discount_total: z.string().nullable(),
  tax_total: z.string().nullable(),
  included_tax_total: z.string().nullable(),
  additional_tax_total: z.string().nullable(),
  delivery_total: z.string().nullable(),
  fee_total: z.string().nullable(),
  gift_card_total: z.string().nullable(),
  store_credit_total: z.string().nullable(),
  total: z.string().nullable(),
  amount_due: z.string().nullable(),
  covered_by_store_credit: z.boolean(),
  payments: z.array(EmailPaymentSchema),
  fulfillment_status: z.enum(ORDER_FULFILLMENT_STATUSES).nullable(),
  payment_status: z.enum(ORDER_PAYMENT_STATUSES).nullable(),
  completed_at: z.string().nullable(),
  billing_address: EmailAddressSchema.nullable(),
  shipping_address: EmailAddressSchema.nullable(),
  customer_name: z.string(),
  total_minus_store_credits: z.string(),
  items: z.array(EmailLineItemSchema),
  promotion_discounts: z.array(EmailAmountLineSchema),
  manual_discounts: z.array(EmailAmountLineSchema),
  fee_lines: z.array(EmailAmountLineSchema),
  po_number: z.string().nullable(),
  order_count: z.number(),
  custom_fields: z.array(EmailCustomFieldSchema),
  fulfillment_groups: z.array(EmailFulfillmentGroupSchema),
  unfulfilled_items: z.array(EmailLineItemSchema),
  delivery_lines: z.array(EmailAmountLineSchema),
});

export type EmailOrderGroup = z.infer<typeof EmailOrderGroupSchema>;
