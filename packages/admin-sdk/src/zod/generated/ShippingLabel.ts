// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode, SHIPPING_LABEL_FORMATS, SHIPPING_LABEL_OWNER_TYPES, SHIPPING_LABEL_SOURCES } from '@spree/sdk-core';

export const ShippingLabelSchema = z.object({
  id: z.string(),
  source: z.enum(SHIPPING_LABEL_SOURCES),
  status: z.string(),
  carrier: z.string().nullable(),
  carrier_name: z.string().nullable(),
  service: z.string().nullable(),
  tracking_number: z.string().nullable(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]).nullable(),
  format: z.enum(SHIPPING_LABEL_FORMATS).nullable(),
  external_id: z.string().nullable(),
  metadata: z.record(z.string(), z.unknown()),
  refunded_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  owner_id: z.string(),
  owner_type: z.enum(SHIPPING_LABEL_OWNER_TYPES),
  cost: z.string(),
  integration_id: z.string().nullable(),
  file_pending: z.boolean(),
  download_url: z.string().nullable(),
});

export type ShippingLabel = z.infer<typeof ShippingLabelSchema>;
