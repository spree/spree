// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { TAX_IDENTIFIER_VALIDATION_STATUSES } from '@spree/sdk-core';

export const TaxIdentifierSchema = z.object({
  id: z.string(),
  kind: z.string(),
  value: z.string(),
  validation_status: z.enum(TAX_IDENTIFIER_VALIDATION_STATUSES).nullable(),
  validated_at: z.string().nullable(),
  validatable: z.boolean(),
});

export type TaxIdentifier = z.infer<typeof TaxIdentifierSchema>;
