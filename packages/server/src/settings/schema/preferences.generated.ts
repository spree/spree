// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { LocaleCode } from '@spree/core'
import { z } from 'zod'
import { boolean, className, code, decimal, integer, oneOf, orNull } from '../../db/stored-values'

/** The settings of a business entity. */
export const businessEntityPreferences = z.object({
  invoiceNumberFormat: z.string().default('INV-{year}-{number}'),
  receiptNumberFormat: z.string().default('REC-{year}-{number}'),
  creditNoteNumberFormat: z.string().default('CN-{year}-{number}'),
  consumerDocument: z.string().default('receipt'),
  invoiceTitle: z.string().nullable().default(null),
  invoiceFooter: z.string().nullable().default(null),
})

export type BusinessEntityPreferences = z.output<typeof businessEntityPreferences>

/** The settings of a channel. */
export const channelPreferences = z.object({
  storefrontAccess: orNull(z.enum(['public', 'prices_hidden', 'login_required', 'company_required'])).default(null),
  guestCheckout: orNull(boolean()).default(null),
  orderRoutingStrategy: orNull(className('Strategy')).default(null),
})

export type ChannelPreferences = z.output<typeof channelPreferences>

/** The settings of a market. */
export const marketPreferences = z.object({
  returnWindowDays: orNull(integer()).default(30),
  withdrawalPeriodDays: orNull(integer()).default(14),
})

export type MarketPreferences = z.output<typeof marketPreferences>

/** The settings of a store. */
export const storePreferences = z.object({
  emailAccentColor: z.string().nullable().default(null),
  emailBackgroundColor: z.string().nullable().default(null),
  emailCardColor: z.string().nullable().default(null),
  emailTextColor: z.string().nullable().default(null),
  emailHeadingColor: z.string().nullable().default(null),
  emailFont: orNull(z.enum(['inter', 'system', 'helvetica', 'georgia', 'roboto', 'lato', 'merriweather'])).default(null),
  adminLocale: orNull(code<LocaleCode>()).default(null),
  timezone: z.string().default('UTC'),
  weightUnit: oneOf(['g', 'kg', 'lb', 'oz'], 'lb'),
  unitSystem: oneOf(['metric', 'imperial'], 'imperial'),
  sendConsumerTransactionalEmails: boolean().default(true),
  sendSellerTransactionalEmails: boolean().default(true),
  invoiceRequestWindowDays: integer().default(90),
  sendInvoiceEmail: boolean().default(true),
  autoIssueInvoices: boolean().default(false),
  defaultCommissionTaxRate: decimal().default('0'),
  autoApproveSellers: boolean().default(false),
  autoApproveSellerProducts: boolean().default(false),
  sellerDigitalAssetsEnabled: boolean().default(false),
  sellerDigitalAssetContentTypes: z.array(z.string()).default(() => ['application/pdf', 'application/epub+zip', 'application/zip', 'application/x-7z-compressed', 'application/gzip', 'application/json', 'text/plain', 'text/csv', 'audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/flac', 'audio/ogg', 'audio/wav', 'audio/x-wav', 'audio/midi', 'video/mp4', 'video/webm', 'video/quicktime', 'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/tiff']),
  reviewSellerDigitalAssetChanges: boolean().default(true),
  sellerOptionAdditions: oneOf(['none', 'values', 'types_and_values'], 'none'),
  payoutProvider: orNull(className('PayoutProvider')).default(null),
  defaultPayoutsScheduleInterval: oneOf(['daily', 'weekly', 'biweekly', 'monthly', 'manual'], 'monthly'),
  defaultMinimumPayoutAmount: decimal().default('0'),
  guestCheckout: boolean().default(true),
  storefrontAccess: oneOf(['public', 'prices_hidden', 'login_required', 'company_required'], 'public'),
  companyRegistration: boolean().default(false),
  autoApproveCompanies: boolean().default(false),
  requireCustomerEmailConfirmation: boolean().default(false),
  customerEmailConfirmationRequiredSince: z.string().nullable().default(null),
  sellerPages: boolean().default(false),
  storefrontUrl: z.string().nullable().default(null),
  specialInstructionsEnabled: boolean().default(false),
  alwaysIncludeConfirmStep: boolean().default(false),
  stockReservationTtlMinutes: integer().default(10),
  captureMethod: oneOf(['checkout', 'on_dispatch', 'manual'], 'checkout'),
  stockReservationsEnabled: boolean().default(true),
  taxUsingShipAddress: boolean().default(true),
  pricingProvider: z.string().default('internal'),
  inventoryProvider: z.string().default('internal'),
  pricingProviderFailurePolicy: oneOf(['fallback', 'strict'], 'strict'),
  inventoryProviderFailurePolicy: oneOf(['fallback', 'strict'], 'fallback'),
  trackInventoryLevels: boolean().default(true),
  lowStockThreshold: integer().default(5),
  abandonedCartAfterHours: integer().default(24),
  showProductsWithoutPrice: boolean().default(false),
  disableSkuValidation: boolean().default(false),
  trackPriceHistory: boolean().default(true),
  priceHistoryRetentionDays: integer().default(30),
  companyFieldEnabled: boolean().default(false),
  addressRequiresCompany: boolean().default(false),
  addressRequiresPhone: boolean().default(false),
  limitDigitalDownloadCount: boolean().default(true),
  limitDigitalDownloadDays: boolean().default(true),
  digitalAssetAuthorizedClicks: integer().default(5),
  digitalAssetAuthorizedDays: integer().default(7),
  digitalAssetLinkExpireTime: integer().default(300),
  giftCardDefaultValidityDays: orNull(integer()).default(null),
  orderRoutingStrategy: className('Strategy').default('rules'),
  documentNumberFormat: oneOf(['sequential', 'random'], 'sequential'),
  orderNumberPrefix: z.string().default('R'),
  orderNumberSuffix: z.string().default(''),
  orderNumberSequenceStart: integer().default(1001),
})

export type StorePreferences = z.output<typeof storePreferences>
