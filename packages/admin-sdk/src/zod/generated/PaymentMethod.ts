// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CustomFieldSchema } from './CustomField';
import { PaymentMethodRuleSchema } from './PaymentMethodRule';

export const PaymentMethodSchema = z.object({
  id: z.string(),
  name: z.string(),
  description: z.string().nullable(),
  type: z.string(),
  session_required: z.boolean(),
  source_required: z.boolean(),
  public_preferences: z.record(z.string(), z.unknown()),
  custom_fields: z.array(CustomFieldSchema).optional(),
  metadata: z.record(z.string(), z.unknown()),
  active: z.boolean(),
  capture_method: z.string().nullable(),
  resolved_capture_method: z.string(),
  storefront_visible: z.boolean(),
  position: z.number(),
  created_at: z.string(),
  updated_at: z.string(),
  unattended_payments_supported: z.boolean(),
  supports_saved_card_linking: z.boolean(),
  supports_saved_card_verification: z.boolean(),
  preferences: z.record(z.string(), z.unknown()),
  logo_url: z.string().nullable(),
  docs_url: z.string().nullable(),
  third_party: z.boolean(),
  rules: z.array(PaymentMethodRuleSchema).optional(),
});

export type PaymentMethod = z.infer<typeof PaymentMethodSchema>;
