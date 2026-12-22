// This file is auto-generated. Do not edit directly.
import { z } from 'zod';

export const DataFeedTypeSchema = z.object({
  type: z.string(),
  label: z.string(),
});

export type DataFeedType = z.infer<typeof DataFeedTypeSchema>;
