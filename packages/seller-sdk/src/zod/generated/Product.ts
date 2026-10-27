// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { PRODUCT_MARKET_AVAILABILITIES } from '@spree/sdk-core';
import { CategorySchema } from './Category';
import { CustomFieldSchema } from './CustomField';
import { MediaSchema } from './Media';
import { OptionTypeSchema } from './OptionType';
import { OptionValueSchema } from './OptionValue';
import { PriceSchema } from './Price';
import { PriceHistorySchema } from './PriceHistory';
import { ProductSubmissionSchema } from './ProductSubmission';
import { SellerSchema } from './Seller';
import { VariantSchema } from './Variant';

export const ProductSchema = z.object({
  id: z.string(),
  pricing_access: z.string().nullable(),
  name: z.string(),
  slug: z.string(),
  gift_card: z.boolean(),
  meta_title: z.string().nullable(),
  meta_description: z.string().nullable(),
  meta_keywords: z.string().nullable(),
  variant_count: z.number(),
  available_on: z.string().nullable(),
  preorder_ships_at: z.string().nullable(),
  purchasable: z.boolean(),
  preorder: z.boolean(),
  in_stock: z.boolean(),
  backorderable: z.boolean(),
  available: z.boolean(),
  description: z.string().nullable(),
  description_html: z.string().nullable(),
  default_variant_id: z.string(),
  buy_box_variant_id: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
  tags: z.array(z.string()),
  storefront_url: z.string().nullable(),
  price: PriceSchema,
  original_price: PriceSchema.nullable(),
  seller_id: z.string().nullable(),
  seller: SellerSchema.optional(),
  primary_media: MediaSchema.optional(),
  media: z.array(MediaSchema).optional(),
  variants: z.array(VariantSchema).optional(),
  default_variant: VariantSchema.optional(),
  option_types: z.array(OptionTypeSchema).optional(),
  option_values: z.array(OptionValueSchema).optional(),
  get categories() { return z.array(CategorySchema).optional(); },
  custom_fields: z.array(CustomFieldSchema).optional(),
  prior_price: PriceHistorySchema.nullable().optional(),
  status: z.string(),
  metadata: z.record(z.string(), z.unknown()),
  created_at: z.string(),
  updated_at: z.string(),
  product_type_id: z.string().nullable(),
  delivery_profile_id: z.string().nullable(),
  total_on_hand: z.number().nullable(),
  market_availability: z.enum(PRODUCT_MARKET_AVAILABILITIES),
  market_ids: z.array(z.string()),
  submission: ProductSubmissionSchema.nullable().optional(),
});

export type Product = z.infer<typeof ProductSchema>;
