// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode, CurrencyCode, LocaleCode } from '@spree/sdk-core';
import type Market from '../../types/generated/Market';
import { CountrySchema } from './Country';

export const MarketSchema = z.object({
  id: z.string(),
  name: z.string(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  default_locale: z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]]),
  tax_inclusive: z.boolean(),
  default: z.boolean(),
  country_codes: z.array(z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]])),
  supported_locales: z.array(z.enum(Object.values(LocaleCode) as [LocaleCode, ...LocaleCode[]])),
  get countries() { return z.array(CountrySchema).optional(); },
  created_at: z.string(),
  updated_at: z.string(),
  tax_provider: z.string().nullable(),
  return_window_days: z.number().nullable(),
  withdrawal_period_days: z.number().nullable(),
  business_entity_id: z.string().nullable(),
}) as unknown as z.ZodObject<{
  id: z.ZodType<Market['id']>;
  name: z.ZodType<Market['name']>;
  currency: z.ZodType<Market['currency']>;
  default_locale: z.ZodType<Market['default_locale']>;
  tax_inclusive: z.ZodType<Market['tax_inclusive']>;
  default: z.ZodType<Market['default']>;
  country_codes: z.ZodType<Market['country_codes']>;
  supported_locales: z.ZodType<Market['supported_locales']>;
  countries: z.ZodOptional<z.ZodType<Exclude<Market['countries'], undefined>>>;
  created_at: z.ZodType<Market['created_at']>;
  updated_at: z.ZodType<Market['updated_at']>;
  tax_provider: z.ZodType<Market['tax_provider']>;
  return_window_days: z.ZodType<Market['return_window_days']>;
  withdrawal_period_days: z.ZodType<Market['withdrawal_period_days']>;
  business_entity_id: z.ZodType<Market['business_entity_id']>;
}>;

export type { Market };
