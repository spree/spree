// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { DATA_REQUEST_KINDS } from '@spree/sdk-core';

export const DataRequestConfirmationRequestedEventSchema = z.object({
  id: z.string(),
  number: z.string(),
  kind: z.enum(DATA_REQUEST_KINDS),
  status: z.string(),
  requested_at: z.string().nullable(),
  completed_at: z.string().nullable(),
  email: z.string(),
  confirmation_token: z.string(),
  store_id: z.string(),
  redirect_url: z.string().optional(),
});

export type DataRequestConfirmationRequestedEvent = z.infer<typeof DataRequestConfirmationRequestedEventSchema>;
