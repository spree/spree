// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const TaxExemptionReasonSchema = z.object({
  id: z.string(),
  name: z.string(),
});

export type TaxExemptionReason = z.infer<typeof TaxExemptionReasonSchema>;
