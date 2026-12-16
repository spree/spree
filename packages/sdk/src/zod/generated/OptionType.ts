// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { OPTION_TYPE_KINDS } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';

export const OptionTypeSchema = z.object({
  id: z.string(),
  name: z.string(),
  label: z.string(),
  position: z.number(),
  kind: z.enum(OPTION_TYPE_KINDS),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type OptionType = z.infer<typeof OptionTypeSchema>;
