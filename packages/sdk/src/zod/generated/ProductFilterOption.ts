// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { OPTION_TYPE_KINDS } from '@spree/sdk-core';
import { ProductFilterOptionValueSchema } from './ProductFilterOptionValue';

export const ProductFilterOptionSchema = z.object({
  id: z.string(),
  type: z.literal('option'),
  name: z.string(),
  label: z.string(),
  kind: z.enum(OPTION_TYPE_KINDS),
  options: z.array(ProductFilterOptionValueSchema),
});

export type ProductFilterOption = z.infer<typeof ProductFilterOptionSchema>;
