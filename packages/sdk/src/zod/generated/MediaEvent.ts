// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { MEDIA_TYPES } from '@spree/sdk-core';

export const MediaEventSchema = z.object({
  id: z.string(),
  viewable_id: z.string(),
  viewable_type: z.string(),
  media_type: z.enum(MEDIA_TYPES),
  position: z.number().nullable(),
  alt: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
});

export type MediaEvent = z.infer<typeof MediaEventSchema>;
