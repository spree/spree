// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { SELLER_OPTION_ADDITIONS } from '@spree/sdk-core';

export const StoreSchema = z.object({
  id: z.string(),
  name: z.string(),
  seller_digital_assets_enabled: z.boolean(),
  seller_digital_asset_content_types: z.array(z.string()),
  review_seller_digital_asset_changes: z.boolean(),
  seller_option_additions: z.enum(SELLER_OPTION_ADDITIONS),
});

export type Store = z.infer<typeof StoreSchema>;
