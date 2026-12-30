// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { DimensionUnit, PURCHASE_UNITS, WeightUnit } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';
import { MediaSchema } from './Media';
import { OptionValueSchema } from './OptionValue';
import { PriceSchema } from './Price';
import { PriceBreakSchema } from './PriceBreak';
import { PriceHistorySchema } from './PriceHistory';
import { SellerSchema } from './Seller';

export const VariantSchema = z.object({
  id: z.string(),
  product_id: z.string(),
  pricing_access: z.string().nullable().optional(),
  gift_card: z.boolean(),
  sku: z.string().nullable(),
  barcode: z.string().nullable(),
  options_text: z.string(),
  track_inventory: z.boolean(),
  media_count: z.number(),
  preorder_ships_at: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
  purchasable: z.boolean(),
  in_stock: z.boolean(),
  backorderable: z.boolean(),
  preorder: z.boolean(),
  weight: z.number().nullable(),
  height: z.number().nullable(),
  width: z.number().nullable(),
  depth: z.number().nullable(),
  weight_unit: z.enum(Object.values(WeightUnit) as [WeightUnit, ...WeightUnit[]]),
  dimensions_unit: z.enum(Object.values(DimensionUnit) as [DimensionUnit, ...DimensionUnit[]]),
  minimum_order_quantity: z.number(),
  order_multiple: z.number(),
  purchase_unit: z.enum(PURCHASE_UNITS),
  units_per_carton: z.number().nullable(),
  price: PriceSchema,
  original_price: PriceSchema.nullable(),
  seller_id: z.string().nullable(),
  seller: SellerSchema.optional(),
  primary_media: MediaSchema.optional(),
  media: z.array(MediaSchema).optional(),
  option_values: z.array(OptionValueSchema),
  custom_fields: z.array(CustomFieldSchema).optional(),
  prior_price: PriceHistorySchema.nullable().optional(),
  price_breaks: z.array(PriceBreakSchema).nullable().optional(),
});

export type Variant = z.infer<typeof VariantSchema>;
