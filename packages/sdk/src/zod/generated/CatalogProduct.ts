// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const CatalogProductSchema = z.object({
  id: z.string(),
  catalog_id: z.string(),
  product_id: z.string(),
});

export type CatalogProduct = z.infer<typeof CatalogProductSchema>;
