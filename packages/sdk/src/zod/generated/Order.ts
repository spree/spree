// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode, LocaleCode, ORDER_FULFILLMENT_STATUSES, ORDER_PAYMENT_STATUSES } from '@spree/sdk-core';
import { AddressSchema } from './Address';
import { AppliedPromotionSchema } from './AppliedPromotion';
import { CustomFieldSchema } from './CustomField';
import { DiscountSchema } from './Discount';
import { FeeSchema } from './Fee';
import { FulfillmentSchema } from './Fulfillment';
import { GiftCardSchema } from './GiftCard';
import { LineItemSchema } from './LineItem';
import { MarketSchema } from './Market';
import { OrderBuyerSchema } from './OrderBuyer';
import { PaymentSchema } from './Payment';

export const OrderSchema = z.object({
  id: z.string(),
  market_id: z.string().nullable(),
  withdrawal_period_ends_at: z.string().nullable(),
  within_withdrawal_period: z.boolean(),
  returns_eligibility: z.object({ eligible: z.boolean(), errors: z.array(z.object({ code: z.string(), message: z.string() })), return_window_ends_at: z.string().nullable(), withdrawal_period_ends_at: z.string().nullable() }).optional(),
  shipping_eq_billing_address: z.boolean(),
  cart_id: z.string().nullable(),
  channel_id: z.string().nullable(),
  company_id: z.string().nullable(),
  company_name: z.string().nullable(),
  buyer: OrderBuyerSchema.nullable().optional(),
  po_document_filename: z.string().nullable(),
  po_document_byte_size: z.number().nullable(),
  pricing_access: z.string().nullable().optional(),
  number: z.string(),
  email: z.string(),
  customer_note: z.string().nullable(),
  po_number: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]).nullable(),
  total_quantity: z.number(),
  coupon_code: z.string().nullable(),
  fulfillment_status: z.enum(ORDER_FULFILLMENT_STATUSES).nullable(),
  payment_status: z.enum(ORDER_PAYMENT_STATUSES).nullable(),
  completed_at: z.string().nullable(),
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
  adjustment_total: z.string().nullable(),
  display_adjustment_total: z.string().nullable(),
  discounts: z.array(AppliedPromotionSchema),
  manual_discounts: z.array(DiscountSchema),
  fees: z.array(FeeSchema),
  items: z.array(LineItemSchema),
  fulfillments: z.array(FulfillmentSchema),
  billing_address: AddressSchema.nullable(),
  shipping_address: AddressSchema.nullable(),
  gift_card: GiftCardSchema.nullable(),
  get market() { return MarketSchema.nullable(); },
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Order = z.infer<typeof OrderSchema>;
