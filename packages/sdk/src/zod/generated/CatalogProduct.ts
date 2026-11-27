// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const CatalogProductSchema = z.object({
  id: z.string(),
  catalog_id: z.string().nullable(),
  product_id: z.string().nullable(),
});

export type CatalogProduct = z.infer<typeof CatalogProductSchema>;
