// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { PAYMENT_GENERAL_FAILURE_KINDS, PAYMENT_SOURCE_TYPES } from '@spree/sdk-core';
import { CreditCardSchema } from './CreditCard';
import { CustomFieldSchema } from './CustomField';
import { PaymentMethodSchema } from './PaymentMethod';
import { PaymentSourceSchema } from './PaymentSource';
import { StoreCreditSchema } from './StoreCredit';

export const PaymentSchema = z.object({
  id: z.string(),
  payment_method_id: z.string(),
  response_code: z.string().nullable(),
  number: z.string(),
  status: z.string(),
  general_failure_kind: z.enum(PAYMENT_GENERAL_FAILURE_KINDS).nullable(),
  amount: z.string().nullable(),
  display_amount: z.string().nullable(),
  source_type: z.enum(PAYMENT_SOURCE_TYPES).nullable(),
  source_id: z.string().nullable(),
  source: z.union([CreditCardSchema, StoreCreditSchema, PaymentSourceSchema]).nullable(),
  payment_method: PaymentMethodSchema,
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Payment = z.infer<typeof PaymentSchema>;
