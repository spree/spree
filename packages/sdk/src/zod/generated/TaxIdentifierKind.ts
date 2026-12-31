// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const TaxIdentifierKindSchema = z.object({
  kind: z.string(),
  name: z.string(),
});

export type TaxIdentifierKind = z.infer<typeof TaxIdentifierKindSchema>;
