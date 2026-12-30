// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { CurrencyCode } from '@spree/sdk-core';
import { CustomFieldSchema } from './CustomField';
import { DigitalLinkSchema } from './DigitalLink';
import { GiftCardSchema } from './GiftCard';
import { GiftCardRecipientSchema } from './GiftCardRecipient';
import { OptionValueSchema } from './OptionValue';
import { SellerSchema } from './Seller';
import { TaxLineSchema } from './TaxLine';

export const LineItemSchema = z.object({
  id: z.string(),
  variant_id: z.string(),
  seller_id: z.string().nullable(),
  preorder: z.boolean(),
  preorder_ships_at: z.string().nullable(),
  pricing_access: z.string().nullable().optional(),
  quantity: z.number(),
  currency: z.enum(Object.values(CurrencyCode) as [CurrencyCode, ...CurrencyCode[]]),
  name: z.string(),
  slug: z.string(),
  options_text: z.string(),
  returnable: z.boolean(),
  gift_card: z.boolean(),
  price: z.string().nullable(),
  display_price: z.string().nullable(),
  total: z.string().nullable(),
  display_total: z.string().nullable(),
  adjustment_total: z.string().nullable(),
  display_adjustment_total: z.string().nullable(),
  additional_tax_total: z.string().nullable(),
  display_additional_tax_total: z.string().nullable(),
  included_tax_total: z.string().nullable(),
  display_included_tax_total: z.string().nullable(),
  discount_total: z.string().nullable(),
  display_discount_total: z.string().nullable(),
  pre_tax_amount: z.string().nullable(),
  display_pre_tax_amount: z.string().nullable(),
  discounted_amount: z.string().nullable(),
  display_discounted_amount: z.string().nullable(),
  display_compare_at_amount: z.string().nullable(),
  compare_at_amount: z.string().nullable(),
  thumbnail_url: z.string().nullable(),
  seller: SellerSchema.optional(),
  option_values: z.array(OptionValueSchema),
  digital_links: z.array(DigitalLinkSchema).optional(),
  tax_lines: z.array(TaxLineSchema).optional(),
  recipient: GiftCardRecipientSchema.nullable(),
  gift_cards: z.array(GiftCardSchema).optional(),
  custom_fields: z.array(CustomFieldSchema).optional(),
});

export type LineItem = z.infer<typeof LineItemSchema>;
