// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { DataFeedFileSchema } from './DataFeedFile';

export const DataFeedSchema = z.object({
  id: z.string(),
  market_id: z.string().nullable(),
  type: z.string(),
  name: z.string(),
  slug: z.string(),
  active: z.boolean(),
  created_at: z.string(),
  updated_at: z.string(),
  files: z.array(DataFeedFileSchema).optional(),
});

export type DataFeed = z.infer<typeof DataFeedSchema>;
