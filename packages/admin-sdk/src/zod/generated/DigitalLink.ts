// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const DigitalLinkSchema = z.object({
  id: z.string(),
  access_counter: z.number(),
  filename: z.string(),
  content_type: z.string(),
  download_url: z.string(),
  expires_at: z.string().nullable(),
  authorizable: z.boolean(),
  expired: z.boolean(),
  access_limit_exceeded: z.boolean(),
  revoked: z.boolean(),
  revoked_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
});

export type DigitalLink = z.infer<typeof DigitalLinkSchema>;
