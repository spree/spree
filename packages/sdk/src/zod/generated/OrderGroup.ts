// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode, ORDER_FULFILLMENT_STATUSES, ORDER_PAYMENT_STATUSES } from '@spree/sdk-core';
import { AddressSchema } from './Address';
import { OrderSchema } from './Order';
import { OrderBuyerSchema } from './OrderBuyer';
import { PaymentSchema } from './Payment';

export const OrderGroupSchema = z.object({
  id: z.string(),
  number: z.string(),
  email: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  buyer: OrderBuyerSchema.nullable().optional(),
  item_total: z.string().nullable(),
  display_item_total: z.string().nullable(),
  discount_total: z.string().nullable(),
  display_discount_total: z.string().nullable(),
  tax_total: z.string().nullable(),
  display_tax_total: z.string().nullable(),
  included_tax_total: z.string().nullable(),
  display_included_tax_total: z.string().nullable(),
  additional_tax_total: z.string().nullable(),
  display_additional_tax_total: z.string().nullable(),
  delivery_total: z.string().nullable(),
  display_delivery_total: z.string().nullable(),
  fee_total: z.string().nullable(),
  display_fee_total: z.string().nullable(),
  gift_card_total: z.string().nullable(),
  display_gift_card_total: z.string().nullable(),
  store_credit_total: z.string().nullable(),
  display_store_credit_total: z.string().nullable(),
  total: z.string().nullable(),
  display_total: z.string().nullable(),
  amount_due: z.string().nullable(),
  display_amount_due: z.string().nullable(),
  covered_by_store_credit: z.boolean(),
  payments: z.array(PaymentSchema),
  fulfillment_status: z.enum(ORDER_FULFILLMENT_STATUSES).nullable(),
  payment_status: z.enum(ORDER_PAYMENT_STATUSES).nullable(),
  completed_at: z.string().nullable(),
  billing_address: AddressSchema.nullable(),
  shipping_address: AddressSchema.nullable(),
  orders: z.array(OrderSchema),
});

export type OrderGroup = z.infer<typeof OrderGroupSchema>;
