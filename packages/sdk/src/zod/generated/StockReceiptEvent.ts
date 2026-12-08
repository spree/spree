// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { STOCK_RECEIPT_RECEIVABLE_TYPES } from '@spree/sdk-core';

export const StockReceiptEventSchema = z.object({
  id: z.string(),
  number: z.string(),
  quantity_accepted_total: z.number(),
  quantity_rejected_total: z.number(),
  received_at: z.string(),
  created_at: z.string(),
  updated_at: z.string(),
  receivable_type: z.enum(STOCK_RECEIPT_RECEIVABLE_TYPES),
  receivable_id: z.string(),
});

export type StockReceiptEvent = z.infer<typeof StockReceiptEventSchema>;
