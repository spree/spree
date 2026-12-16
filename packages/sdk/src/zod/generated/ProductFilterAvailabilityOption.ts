// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { STOCK_AVAILABILITIES } from '@spree/sdk-core';

export const ProductFilterAvailabilityOptionSchema = z.object({
  id: z.enum(STOCK_AVAILABILITIES),
  count: z.number(),
});

export type ProductFilterAvailabilityOption = z.infer<typeof ProductFilterAvailabilityOptionSchema>;
