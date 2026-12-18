// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { STOREFRONT_WEBHOOK_STATUSES } from '@spree/sdk-core';
import { WebhookEndpointSchema } from './WebhookEndpoint';

export const StorefrontWebhookSchema = z.object({
  url: z.string().nullable(),
  status: z.enum(STOREFRONT_WEBHOOK_STATUSES),
  subscriptions: z.array(z.string()),
  endpoint: WebhookEndpointSchema.nullable(),
});

export type StorefrontWebhook = z.infer<typeof StorefrontWebhookSchema>;
