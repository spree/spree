// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const OauthGrantSchema = z.object({
  id: z.string(),
  created_at: z.string(),
  client_name: z.string(),
  client_id: z.string(),
  scopes: z.array(z.string()),
});

export type OauthGrant = z.infer<typeof OauthGrantSchema>;
