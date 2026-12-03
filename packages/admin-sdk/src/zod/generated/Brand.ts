// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CustomFieldSchema } from './CustomField';

export const BrandSchema = z.object({
  id: z.string(),
  name: z.string(),
  slug: z.string(),
  custom_fields: z.array(CustomFieldSchema).optional(),
  metadata: z.record(z.string(), z.unknown()),
  created_at: z.string(),
  updated_at: z.string(),
});

export type Brand = z.infer<typeof BrandSchema>;
