// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { DATA_FEED_ERROR_CODES, LocaleCode } from '@spree/sdk-core';

export const DataFeedFileSchema = z.object({
  id: z.string(),
  market_id: z.string(),
  locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]),
  storefront_url: z.string().nullable(),
  item_count: z.number(),
  error_code: z.enum(DATA_FEED_ERROR_CODES).nullable(),
  generated_at: z.string().nullable(),
  updated_at: z.string(),
  market_name: z.string(),
});

export type DataFeedFile = z.infer<typeof DataFeedFileSchema>;
