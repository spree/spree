// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode, CurrencyCode, LocaleCode } from '@spree/sdk-core';

export const EmailMarketSchema = z.object({
  id: z.string(),
  name: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  default_locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]),
  tax_inclusive: z.boolean(),
  default: z.boolean(),
  country_codes: z.array(z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]])),
  country_isos: z.array(z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]])),
  supported_locales: z.array(z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]])),
});

export type EmailMarket = z.infer<typeof EmailMarketSchema>;
