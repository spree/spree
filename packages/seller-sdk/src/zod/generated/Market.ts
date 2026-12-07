// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode, CurrencyCode, LocaleCode } from '@spree/sdk-core';
import { CountrySchema } from './Country';

export const MarketSchema = z.object({
  id: z.string(),
  name: z.string(),
  currency: z.enum(CurrencyCode),
  default_locale: z.enum(LocaleCode),
  tax_inclusive: z.boolean(),
  default: z.boolean(),
  country_codes: z.array(z.enum(CountryCode)),
  supported_locales: z.array(z.enum(LocaleCode)),
  countries: z.array(CountrySchema).optional(),
});

export type Market = z.infer<typeof MarketSchema>;
