// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AddressSchema } from './Address';
import { AppliedPromotionSchema } from './AppliedPromotion';
import { CustomFieldSchema } from './CustomField';
import { FreightSummarySchema } from './FreightSummary';
import { LineItemSchema } from './LineItem';
import { MarketSchema } from './Market';

export const CartSchema = z.object({
  id: z.string(),
  market_id: z.string().nullable(),
  channel_id: z.string().nullable(),
  preferred_stock_location_id: z.string().nullable(),
  company_id: z.string().nullable(),
  company_name: z.string().nullable(),
  po_number_required: z.boolean(),
  po_document_filename: z.string().nullable(),
  po_document_byte_size: z.number().nullable(),
  token: z.string(),
  email: z.string().nullable(),
  customer_note: z.string().nullable(),
  po_number: z.string().nullable(),
  currency: z.string(),
  locale: z.string().nullable(),
  total_quantity: z.number(),
  warnings: z.array(z.object({ code: z.string(), message: z.string(), line_item_id: z.string().optional(), variant_id: z.string().optional(), item_index: z.number().optional() })),
  coupon_code: z.string().nullable(),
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
  adjustment_total: z.string().nullable(),
  current_step: z.string(),
  completed_steps: z.array(z.string()),
  requirements: z.array(z.object({ step: z.string(), field: z.string(), code: z.string(), message: z.string(), line_item_id: z.string().optional() })),
  order_minimum: z.string().nullable(),
  order_minimum_shortfall: z.string().nullable(),
  below_order_minimum: z.boolean().nullable(),
  freight_summary: FreightSummarySchema.nullable(),
  shipping_eq_billing_address: z.boolean(),
  items: z.array(LineItemSchema),
  billing_address: AddressSchema.nullable(),
  shipping_address: AddressSchema.nullable(),
  get market() { return MarketSchema.nullable(); },
  custom_fields: z.array(CustomFieldSchema).optional(),
  completed_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  applied_promotions: z.array(AppliedPromotionSchema),
});

export type Cart = z.infer<typeof CartSchema>;
