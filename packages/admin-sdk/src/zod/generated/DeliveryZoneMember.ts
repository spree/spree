// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode, DELIVERY_ZONE_MEMBER_TYPES } from '@spree/sdk-core';

export const DeliveryZoneMemberSchema = z.object({
  id: z.string(),
  member_type: z.enum(DELIVERY_ZONE_MEMBER_TYPES),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  state_code: z.string().nullable(),
  postal_code_prefix: z.string().nullable(),
  postal_code_from: z.string().nullable(),
  postal_code_to: z.string().nullable(),
  country_name: z.string().nullable(),
  state_name: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
});

export type DeliveryZoneMember = z.infer<typeof DeliveryZoneMemberSchema>;
