// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { FILE_UPLOAD_VISIBILITIES } from '@spree/sdk-core';
import { FileUploadTargetSchema } from './FileUploadTarget';

export const FileUploadSchema = z.object({
  signed_id: z.string(),
  filename: z.string(),
  content_type: z.string(),
  byte_size: z.number(),
  visibility: z.enum(FILE_UPLOAD_VISIBILITIES),
  expires_at: z.string(),
  upload: FileUploadTargetSchema.nullable(),
});

export type FileUpload = z.infer<typeof FileUploadSchema>;
