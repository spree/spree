// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CATALOG_ASSIGNABLE_TYPES } from '@spree/sdk-core';

export const CatalogAssignmentSchema = z.object({
  id: z.string(),
  created_at: z.string(),
  catalog_id: z.string(),
  assignable_type: z.enum(CATALOG_ASSIGNABLE_TYPES),
  assignable_id: z.string(),
  assignable_name: z.string().nullable(),
});

export type CatalogAssignment = z.infer<typeof CatalogAssignmentSchema>;
