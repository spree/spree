// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';

export const CurrencySchema = z.object({
  iso_code: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  name: z.string(),
  symbol: z.string(),
  decimal_places: z.number(),
});

export type Currency = z.infer<typeof CurrencySchema>;
