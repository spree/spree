// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { ImportMappingSchema } from './ImportMapping';

export const ImportSchema = z.object({
  id: z.string(),
  number: z.string(),
  rows_count: z.number(),
  created_at: z.string(),
  updated_at: z.string(),
  type: z.string().nullable(),
  status: z.string(),
  store_id: z.string().nullable(),
  seller_id: z.string().nullable(),
  user_id: z.string().nullable(),
  processing_errors: z.string().nullable(),
  delimiter: z.string(),
  preset: z.string().nullable(),
  options: z.record(z.string(), z.string()),
  skip_events: z.boolean(),
  update_existing: z.boolean(),
  previous_import_id: z.string().nullable(),
  skipped_rows_count: z.number(),
  available_options: z.array(z.object({ name: z.string(), type: z.string(), required: z.boolean(), label: z.string(), help: z.string().nullable(), default: z.string().nullable(), value: z.string().nullable() })),
  option_choices: z.array(z.object({ value: z.string(), label: z.string(), option: z.string() })),
  scan: z.object({ status: z.string(), error: z.string().nullable(), rows_count: z.number().nullable(), groups_count: z.number().nullable(), key_field: z.string().nullable(), records_count: z.number().nullable(), new_count: z.number().nullable(), existing_count: z.number().nullable() }).nullable(),
  scan_values: z.record(z.string(), z.array(z.string())),
  preflight_problems: z.array(z.object({ code: z.string(), message: z.string(), field: z.string().nullable(), value: z.string().nullable(), count: z.number(), rows: z.array(z.number()) })),
  preflight_sample: z.record(z.string(), z.string()).nullable(),
  price_list_id: z.string().nullable(),
  seller_name: z.string().nullable(),
  original_filename: z.string().nullable(),
  original_byte_size: z.number().nullable(),
  original_file_url: z.string().nullable(),
  completed_rows_count: z.number(),
  failed_rows_count: z.number(),
  schema_fields: z.array(z.object({ name: z.string(), label: z.string(), required: z.boolean() })),
  csv_headers: z.array(z.string()),
  sample_row: z.record(z.string(), z.string().nullable()),
  mappings: z.array(ImportMappingSchema),
});

export type Import = z.infer<typeof ImportSchema>;
