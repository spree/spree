// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode } from '@spree/sdk-core';

export const EmailStockLocationSchema = z.object({
  id: z.string(),
  name: z.string(),
  address1: z.string().nullable(),
  city: z.string().nullable(),
  zipcode: z.string().nullable(),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  country_name: z.string().nullable(),
  state_code: z.string().nullable(),
  state_text: z.string().nullable(),
  country_iso: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  state_abbr: z.string().nullable(),
  pickup_ready_in_minutes: z.number().nullable(),
  pickup_instructions: z.string().nullable(),
  address2: z.string().nullable(),
});

export type EmailStockLocation = z.infer<typeof EmailStockLocationSchema>;
