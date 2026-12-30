// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const EmailCustomFieldSchema = z.object({
  id: z.string(),
  label: z.string(),
  field_type: z.string(),
  key: z.string(),
  value: z.any(),
  display_value: z.string(),
});

export type EmailCustomField = z.infer<typeof EmailCustomFieldSchema>;
