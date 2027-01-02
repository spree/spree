import {
  DOCUMENT_NUMBER_FORMATS,
  PROVIDER_FAILURE_POLICIES,
  STOREFRONT_ACCESSES,
  UNIT_SYSTEMS,
  WeightUnit,
} from '@spree/core'
import { storedLocaleCodeSchema } from '@spree/dashboard-core'
import { requiredMessage } from '@spree/dashboard-ui'
import { z } from 'zod/v4'

// Prefix/suffix accept the characters that read cleanly on an invoice and
// survive a phone call: uppercase letters, digits, dash and hash.
const NUMBER_AFFIX_PATTERN = /^[A-Z0-9#-]*$/

/** Spree's own catalog and stock records — the default for both providers. */
export const INTERNAL_PROVIDER_KEY = 'internal'

export const storeSettingsFormSchema = z.object({
  name: z.string().min(1, { error: requiredMessage('store.name') }),
  seo_title: z.string(),
  meta_description: z.string(),
  meta_keywords: z.string(),
  facebook: z.string(),
  twitter: z.string(),
  instagram: z.string(),
  // Image triple for the store logo. See ResourceImageField.
  logo_signed_id: z.string().nullable(),
  logo_preview_url: z.string().nullable(),
  logo_cleared: z.boolean(),
  // A language the server does not list is refused there, under this field,
  // rather than here, where a stored one would block every other setting.
  admin_locale: storedLocaleCodeSchema.or(z.literal('')).nullable().optional(),
  timezone: z.string().min(1, { error: requiredMessage('store.timezone') }),
  unit_system: z.enum(UNIT_SYSTEMS),
  weight_unit: z.enum(WeightUnit),
  pricing_provider: z.string(),
  inventory_provider: z.string(),
  pricing_provider_failure_policy: z.enum(PROVIDER_FAILURE_POLICIES),
  inventory_provider_failure_policy: z.enum(PROVIDER_FAILURE_POLICIES),
  track_inventory_levels: z.boolean(),
  stock_reservations_enabled: z.boolean(),
  low_stock_threshold: z.coerce
    .number()
    .int()
    .min(0, { error: requiredMessage('store.low_stock_threshold') }),
  track_price_history: z.boolean(),
  show_products_without_price: z.boolean(),
  disable_sku_validation: z.boolean(),
  document_number_format: z.enum(DOCUMENT_NUMBER_FORMATS),
  order_number_prefix: z
    .string()
    .max(10)
    .regex(NUMBER_AFFIX_PATTERN, { error: 'admin.fields.store.order_number_prefix.invalid' }),
  order_number_suffix: z
    .string()
    .max(10)
    .regex(NUMBER_AFFIX_PATTERN, { error: 'admin.fields.store.order_number_suffix.invalid' }),
  order_number_sequence_start: z.coerce.number().int().min(1),
  auto_issue_invoices: z.boolean(),
  send_invoice_email: z.boolean(),
  // A cleared field is refused rather than coerced to 0, which turns
  // invoice requests off.
  invoice_request_window_days: z.preprocess(
    (value) => (value === '' ? undefined : value),
    z.coerce
      .number({ error: requiredMessage('store.invoice_request_window_days') })
      .int()
      .min(0, { error: requiredMessage('store.invoice_request_window_days') }),
  ),
  // Store-wide download allowances. Individual files can override the numbers;
  // switching a limit off here removes it for the whole store.
  limit_digital_download_count: z.boolean(),
  digital_asset_authorized_clicks: z.coerce
    .number()
    .int()
    .min(1, { error: requiredMessage('store.digital_asset_authorized_clicks') }),
  limit_digital_download_days: z.boolean(),
  digital_asset_authorized_days: z.coerce
    .number()
    .int()
    .min(1, { error: requiredMessage('store.digital_asset_authorized_days') }),
  // Null means a bought gift card never expires; the input sends null when emptied.
  gift_card_default_validity_days: z.union([z.null(), z.coerce.number().int().min(1)]),
})

export type StoreSettingsFormValues = z.infer<typeof storeSettingsFormSchema>

/** The storefront, checkout and address settings, saved from their own page. */
export const storefrontSettingsFormSchema = z.object({
  storefront_access: z.enum(STOREFRONT_ACCESSES),
  company_registration: z.boolean(),
  auto_approve_companies: z.boolean(),
  require_customer_email_confirmation: z.boolean(),
  seller_pages: z.boolean(),
  guest_checkout: z.boolean(),
  always_include_confirm_step: z.boolean(),
  company_field_enabled: z.boolean(),
  address_requires_phone: z.boolean(),
})

export type StorefrontSettingsFormValues = z.infer<typeof storefrontSettingsFormSchema>
