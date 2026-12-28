// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const DataFeedTypeSchema = z.object({
  type: z.string(),
  label: z.string(),
  description: z.string().nullable(),
  logo_url: z.string().nullable(),
  single_market: z.boolean(),
});

export type DataFeedType = z.infer<typeof DataFeedTypeSchema>;
