// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COMPANY_KINDS } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';

export const CompanySchema = z.object({
  id: z.string(),
  name: z.string(),
  kind: z.enum(COMPANY_KINDS),
  status: z.string(),
  po_number_required: z.boolean(),
  parent_id: z.string().nullable(),
  ancestors: z.array(z.object({ id: z.string(), name: z.string(), kind: z.string() })),
  permissions: z.array(z.string()).optional(),
  awaiting_email_confirmation: z.boolean().optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Company = z.infer<typeof CompanySchema>;
