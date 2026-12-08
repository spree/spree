// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { STOCK_RECEIPT_LINE_TYPES, STOCK_RECEIPT_REJECTION_REASONS } from '@spree/sdk-core';

export const StockReceiptItemSchema = z.object({
  id: z.string(),
  quantity_accepted: z.number(),
  quantity_rejected: z.number(),
  rejection_reason: z.enum(STOCK_RECEIPT_REJECTION_REASONS).nullable(),
  notes: z.string().nullable(),
  line_type: z.enum(STOCK_RECEIPT_LINE_TYPES),
  line_id: z.string().nullable(),
  variant_id: z.string().nullable(),
  product_id: z.string().nullable(),
  variant_name: z.string().nullable(),
  variant_sku: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
});

export type StockReceiptItem = z.infer<typeof StockReceiptItemSchema>;
