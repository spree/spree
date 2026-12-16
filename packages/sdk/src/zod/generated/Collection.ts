// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COLLECTION_SORT_ORDERS } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';

export const CollectionSchema = z.object({
  id: z.string(),
  name: z.string(),
  permalink: z.string(),
  position: z.number(),
  sort_order: z.enum(COLLECTION_SORT_ORDERS),
  meta_title: z.string().nullable(),
  meta_description: z.string().nullable(),
  meta_keywords: z.string().nullable(),
  products_count: z.number(),
  description: z.string(),
  description_html: z.string(),
  image_url: z.string().nullable(),
  square_image_url: z.string().nullable(),
  image_alt: z.string().nullable(),
  square_image_alt: z.string().nullable(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type Collection = z.infer<typeof CollectionSchema>;
