// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COMPANY_KINDS } from '@spree/sdk-core';
import type Company from '../../types/generated/Company';
import { AddressSchema } from './Address';
import { CompanyMembershipSchema } from './CompanyMembership';
import { CustomFieldSchema } from './CustomField';

export const CompanySchema = z.object({
  id: z.string(),
  name: z.string(),
  kind: z.enum(COMPANY_KINDS),
  status: z.string(),
  po_number_required: z.boolean(),
  parent_id: z.string().nullable(),
  ancestors: z.array(z.object({ id: z.string(), name: z.string(), kind: z.string() })),
  custom_fields: z.array(CustomFieldSchema).optional(),
  external_references: z.record(z.string(), z.string()),
  metadata: z.record(z.string(), z.unknown()).nullable(),
  created_at: z.string(),
  updated_at: z.string(),
  registered_by_id: z.string().nullable(),
  awaiting_email_confirmation: z.boolean(),
  children_count: z.number(),
  members_count: z.number(),
  get children() { return z.array(CompanySchema).optional(); },
  addresses: z.array(AddressSchema).optional(),
  get memberships() { return z.array(CompanyMembershipSchema).optional(); },
}) as unknown as z.ZodObject<{
  id: z.ZodType<Company['id']>;
  name: z.ZodType<Company['name']>;
  kind: z.ZodType<Company['kind']>;
  status: z.ZodType<Company['status']>;
  po_number_required: z.ZodType<Company['po_number_required']>;
  parent_id: z.ZodType<Company['parent_id']>;
  ancestors: z.ZodType<Company['ancestors']>;
  custom_fields: z.ZodOptional<z.ZodType<Exclude<Company['custom_fields'], undefined>>>;
  external_references: z.ZodType<Company['external_references']>;
  metadata: z.ZodType<Company['metadata']>;
  created_at: z.ZodType<Company['created_at']>;
  updated_at: z.ZodType<Company['updated_at']>;
  registered_by_id: z.ZodType<Company['registered_by_id']>;
  awaiting_email_confirmation: z.ZodType<Company['awaiting_email_confirmation']>;
  children_count: z.ZodType<Company['children_count']>;
  members_count: z.ZodType<Company['members_count']>;
  children: z.ZodOptional<z.ZodType<Exclude<Company['children'], undefined>>>;
  addresses: z.ZodOptional<z.ZodType<Exclude<Company['addresses'], undefined>>>;
  memberships: z.ZodOptional<z.ZodType<Exclude<Company['memberships'], undefined>>>;
}>;

export type { Company };
