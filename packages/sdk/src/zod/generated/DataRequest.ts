// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { DATA_REQUEST_KINDS } from '@spree/sdk-core';

export const DataRequestSchema = z.object({
  id: z.string(),
  number: z.string(),
  kind: z.enum(DATA_REQUEST_KINDS),
  status: z.string(),
  requested_at: z.string().nullable(),
  completed_at: z.string().nullable(),
  expires_at: z.string().nullable(),
  download_url: z.string().nullable(),
});

export type DataRequest = z.infer<typeof DataRequestSchema>;
