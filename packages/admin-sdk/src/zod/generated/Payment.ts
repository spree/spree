// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { PAYMENT_FAILURE_CATEGORIES, PAYMENT_FAILURE_KINDS, PAYMENT_SOURCE_TYPES } from '@spree/sdk-core';
import type Payment from '../../types/generated/Payment';
import { CreditCardSchema } from './CreditCard';
import { CustomFieldSchema } from './CustomField';
import { OrderSchema } from './Order';
import { PaymentCaptureEventSchema } from './PaymentCaptureEvent';
import { PaymentMethodSchema } from './PaymentMethod';
import { PaymentSourceSchema } from './PaymentSource';
import { PaymentSplitSchema } from './PaymentSplit';
import { RefundSchema } from './Refund';
import { StoreCreditSchema } from './StoreCredit';

export const PaymentSchema = z.object({
  id: z.string(),
  payment_method_id: z.string(),
  response_code: z.string().nullable(),
  number: z.string(),
  status: z.string(),
  failure_category: z.enum(PAYMENT_FAILURE_CATEGORIES).nullable(),
  amount: z.string(),
  source_type: z.enum(PAYMENT_SOURCE_TYPES).nullable(),
  source_id: z.string().nullable(),
  get source() { return z.union([CreditCardSchema, StoreCreditSchema, PaymentSourceSchema]).nullable(); },
  payment_method: PaymentMethodSchema.optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
  external_references: z.record(z.string(), z.string()),
  metadata: z.record(z.string(), z.unknown()),
  avs_response: z.string().nullable(),
  cvv_response_code: z.string().nullable(),
  cvv_response_message: z.string().nullable(),
  gateway_dashboard_payment_url: z.string().nullable(),
  requested_action: z.string().nullable(),
  failure_kind: z.enum(PAYMENT_FAILURE_KINDS).nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  avs_risky: z.boolean(),
  cvv_risky: z.boolean(),
  can_void: z.boolean(),
  can_capture: z.boolean(),
  can_authorize: z.boolean(),
  captured_amount: z.string(),
  refundable_amount: z.string(),
  order_id: z.string().nullable(),
  capture_events: z.array(PaymentCaptureEventSchema).optional(),
  get order() { return OrderSchema.optional(); },
  get refunds() { return z.array(RefundSchema).optional(); },
  payment_splits: z.array(PaymentSplitSchema).optional(),
}) as unknown as z.ZodObject<{
  id: z.ZodType<Payment['id']>;
  payment_method_id: z.ZodType<Payment['payment_method_id']>;
  response_code: z.ZodType<Payment['response_code']>;
  number: z.ZodType<Payment['number']>;
  status: z.ZodType<Payment['status']>;
  failure_category: z.ZodType<Payment['failure_category']>;
  amount: z.ZodType<Payment['amount']>;
  source_type: z.ZodType<Payment['source_type']>;
  source_id: z.ZodType<Payment['source_id']>;
  source: z.ZodType<Payment['source']>;
  payment_method: z.ZodOptional<z.ZodType<Exclude<Payment['payment_method'], undefined>>>;
  custom_fields: z.ZodOptional<z.ZodType<Exclude<Payment['custom_fields'], undefined>>>;
  external_references: z.ZodType<Payment['external_references']>;
  metadata: z.ZodType<Payment['metadata']>;
  avs_response: z.ZodType<Payment['avs_response']>;
  cvv_response_code: z.ZodType<Payment['cvv_response_code']>;
  cvv_response_message: z.ZodType<Payment['cvv_response_message']>;
  gateway_dashboard_payment_url: z.ZodType<Payment['gateway_dashboard_payment_url']>;
  requested_action: z.ZodType<Payment['requested_action']>;
  failure_kind: z.ZodType<Payment['failure_kind']>;
  created_at: z.ZodType<Payment['created_at']>;
  updated_at: z.ZodType<Payment['updated_at']>;
  avs_risky: z.ZodType<Payment['avs_risky']>;
  cvv_risky: z.ZodType<Payment['cvv_risky']>;
  can_void: z.ZodType<Payment['can_void']>;
  can_capture: z.ZodType<Payment['can_capture']>;
  can_authorize: z.ZodType<Payment['can_authorize']>;
  captured_amount: z.ZodType<Payment['captured_amount']>;
  refundable_amount: z.ZodType<Payment['refundable_amount']>;
  order_id: z.ZodType<Payment['order_id']>;
  capture_events: z.ZodOptional<z.ZodType<Exclude<Payment['capture_events'], undefined>>>;
  order: z.ZodOptional<z.ZodType<Exclude<Payment['order'], undefined>>>;
  refunds: z.ZodOptional<z.ZodType<Exclude<Payment['refunds'], undefined>>>;
  payment_splits: z.ZodOptional<z.ZodType<Exclude<Payment['payment_splits'], undefined>>>;
}>;

export type { Payment };
