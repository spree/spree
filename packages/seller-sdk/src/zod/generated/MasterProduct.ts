// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import type MasterProduct from '../../types/generated/MasterProduct';
import { CategorySchema } from './Category';
import { CustomFieldSchema } from './CustomField';
import { MediaSchema } from './Media';
import { OptionTypeSchema } from './OptionType';
import { OptionValueSchema } from './OptionValue';
import { PriceSchema } from './Price';
import { PriceHistorySchema } from './PriceHistory';
import { SellerSchema } from './Seller';
import { VariantSchema } from './Variant';

export const MasterProductSchema = z.object({
  id: z.string(),
  name: z.string(),
  slug: z.string(),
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
  price: PriceSchema,
  original_price: PriceSchema.nullable(),
  seller_id: z.string().nullable(),
  seller: SellerSchema.optional(),
  primary_media: MediaSchema.optional(),
  media: z.array(MediaSchema).optional(),
  get variants() { return z.array(VariantSchema).optional(); },
  get default_variant() { return VariantSchema.optional(); },
  option_types: z.array(OptionTypeSchema).optional(),
  option_values: z.array(OptionValueSchema).optional(),
  get categories() { return z.array(CategorySchema).optional(); },
  custom_fields: z.array(CustomFieldSchema).optional(),
  prior_price: PriceHistorySchema.nullable().optional(),
}) as unknown as z.ZodObject<{
  id: z.ZodType<MasterProduct['id']>;
  name: z.ZodType<MasterProduct['name']>;
  slug: z.ZodType<MasterProduct['slug']>;
  meta_title: z.ZodType<MasterProduct['meta_title']>;
  meta_description: z.ZodType<MasterProduct['meta_description']>;
  meta_keywords: z.ZodType<MasterProduct['meta_keywords']>;
  variant_count: z.ZodType<MasterProduct['variant_count']>;
  available_on: z.ZodType<MasterProduct['available_on']>;
  preorder_ships_at: z.ZodType<MasterProduct['preorder_ships_at']>;
  purchasable: z.ZodType<MasterProduct['purchasable']>;
  preorder: z.ZodType<MasterProduct['preorder']>;
  in_stock: z.ZodType<MasterProduct['in_stock']>;
  backorderable: z.ZodType<MasterProduct['backorderable']>;
  available: z.ZodType<MasterProduct['available']>;
  description: z.ZodType<MasterProduct['description']>;
  description_html: z.ZodType<MasterProduct['description_html']>;
  default_variant_id: z.ZodType<MasterProduct['default_variant_id']>;
  buy_box_variant_id: z.ZodType<MasterProduct['buy_box_variant_id']>;
  thumbnail_url: z.ZodType<MasterProduct['thumbnail_url']>;
  tags: z.ZodType<MasterProduct['tags']>;
  price: z.ZodType<MasterProduct['price']>;
  original_price: z.ZodType<MasterProduct['original_price']>;
  seller_id: z.ZodType<MasterProduct['seller_id']>;
  seller: z.ZodOptional<z.ZodType<Exclude<MasterProduct['seller'], undefined>>>;
  primary_media: z.ZodOptional<z.ZodType<Exclude<MasterProduct['primary_media'], undefined>>>;
  media: z.ZodOptional<z.ZodType<Exclude<MasterProduct['media'], undefined>>>;
  variants: z.ZodOptional<z.ZodType<Exclude<MasterProduct['variants'], undefined>>>;
  default_variant: z.ZodOptional<z.ZodType<Exclude<MasterProduct['default_variant'], undefined>>>;
  option_types: z.ZodOptional<z.ZodType<Exclude<MasterProduct['option_types'], undefined>>>;
  option_values: z.ZodOptional<z.ZodType<Exclude<MasterProduct['option_values'], undefined>>>;
  categories: z.ZodOptional<z.ZodType<Exclude<MasterProduct['categories'], undefined>>>;
  custom_fields: z.ZodOptional<z.ZodType<Exclude<MasterProduct['custom_fields'], undefined>>>;
  prior_price: z.ZodOptional<z.ZodType<Exclude<MasterProduct['prior_price'], undefined>>>;
}>;

export type { MasterProduct };
