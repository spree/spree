// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CustomFieldSchema } from './CustomField';

export const StoreSchema = z.object({
  id: z.string(),
  name: z.string(),
  seo_title: z.string().nullable(),
  meta_description: z.string().nullable(),
  meta_keywords: z.string().nullable(),
  facebook: z.string().nullable(),
  twitter: z.string().nullable(),
  instagram: z.string().nullable(),
  customer_support_email: z.string().nullable(),
  logo_url: z.string().nullable(),
  storefront_url: z.string().nullable(),
  company_registration: z.boolean(),
  seller_pages: z.boolean(),
  signing_jwk: z.object({ kty: z.string(), crv: z.string(), x: z.string(), y: z.string(), kid: z.string(), use: z.string(), alg: z.string() }).nullable().optional(),
  server_side_key: z.boolean().optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Store = z.infer<typeof StoreSchema>;
