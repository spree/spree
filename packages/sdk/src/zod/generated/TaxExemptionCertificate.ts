// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CountryCode } from '@spree/sdk-core';

export const TaxExemptionCertificateSchema = z.object({
  id: z.string(),
  certificate_number: z.string(),
  status: z.string(),
  country_code: z.enum(Object.values(CountryCode) as [CountryCode, ...CountryCode[]]).nullable(),
  state_code: z.string().nullable(),
  issuing_authority: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  company_id: z.string(),
  tax_exemption_reason_id: z.string().nullable(),
  issued_at: z.string().nullable(),
  expires_at: z.string().nullable(),
  active: z.boolean(),
  lapsed: z.boolean(),
  withdrawable: z.boolean(),
  submitted_by_customer: z.boolean(),
  tax_exemption_reason_name: z.string().nullable(),
  document_filename: z.string().nullable(),
  document_url: z.string().nullable(),
});

export type TaxExemptionCertificate = z.infer<typeof TaxExemptionCertificateSchema>;
