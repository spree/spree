// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const EmailConfirmationRequestedEventSchema = z.object({
  id: z.string(),
  email: z.string(),
  confirmation_token: z.string(),
  store_id: z.string(),
});

export type EmailConfirmationRequestedEvent = z.infer<typeof EmailConfirmationRequestedEventSchema>;
