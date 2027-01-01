// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { STOREFRONT_ACCESSES } from '@spree/sdk-core';

export const StorefrontSchema = z.object({
  storefront_url: z.string().nullable(),
  status: z.string(),
  key_id: z.string().nullable(),
  secret_key: z.string().nullable(),
  storefront_access: z.enum(STOREFRONT_ACCESSES),
  guest_checkout: z.boolean(),
  company_registration: z.boolean(),
  auto_approve_companies: z.boolean(),
  require_customer_email_confirmation: z.boolean(),
  seller_pages: z.boolean(),
  always_include_confirm_step: z.boolean(),
  company_field_enabled: z.boolean(),
  address_requires_phone: z.boolean(),
  checked_at: z.string().nullable(),
  sync_error: z.string().nullable(),
});

export type Storefront = z.infer<typeof StorefrontSchema>;
