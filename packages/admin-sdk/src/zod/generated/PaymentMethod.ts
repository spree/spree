// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { AgentPaymentHandlerSchema } from './AgentPaymentHandler';
import { AgentPaymentRequirementSchema } from './AgentPaymentRequirement';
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
  agent_payment_handlers: z.array(AgentPaymentHandlerSchema),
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
  agent_payments_supported: z.boolean(),
  agent_payments_enabled: z.boolean(),
  agent_payment_requirements: z.array(AgentPaymentRequirementSchema).optional(),
  preferences: z.record(z.string(), z.unknown()),
  logo_url: z.string().nullable(),
  docs_url: z.string().nullable(),
  third_party: z.boolean(),
  rules: z.array(PaymentMethodRuleSchema).optional(),
});

export type PaymentMethod = z.infer<typeof PaymentMethodSchema>;
