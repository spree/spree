// This file is auto-generated from Spree's preference declarations by `pnpm generate:sdk-types`. Do not edit directly.
import type { Declarations, PreferencesOf } from '../../db/preferences'

export const BUSINESS_ENTITY_PREFERENCES = {
  invoiceNumberFormat: { type: 'string', default: 'INV-{year}-{number}' },
  receiptNumberFormat: { type: 'string', default: 'REC-{year}-{number}' },
  creditNoteNumberFormat: { type: 'string', default: 'CN-{year}-{number}' },
  consumerDocument: { type: 'string', default: 'receipt' },
  invoiceTitle: { type: 'string', nullable: true },
  invoiceFooter: { type: 'string', nullable: true },
} as const satisfies Declarations

/** The settings of a business entity. Add your own by declaration merging. */
export interface BusinessEntityPreferences extends PreferencesOf<typeof BUSINESS_ENTITY_PREFERENCES> {}

export const CHANNEL_PREFERENCES = {
  storefrontAccess: { type: 'string', values: ['public', 'prices_hidden', 'login_required', 'company_required'], nullable: true },
  guestCheckout: { type: 'boolean', nullable: true },
  orderRoutingStrategy: { type: 'className', family: 'Strategy', nullable: true },
} as const satisfies Declarations

/** The settings of a channel. Add your own by declaration merging. */
export interface ChannelPreferences extends PreferencesOf<typeof CHANNEL_PREFERENCES> {}

export const MARKET_PREFERENCES = {
  returnWindowDays: { type: 'integer', nullable: true, default: 30 },
  withdrawalPeriodDays: { type: 'integer', nullable: true, default: 14 },
} as const satisfies Declarations

/** The settings of a market. Add your own by declaration merging. */
export interface MarketPreferences extends PreferencesOf<typeof MARKET_PREFERENCES> {}

export const STORE_PREFERENCES = {
  emailAccentColor: { type: 'string', nullable: true },
  emailBackgroundColor: { type: 'string', nullable: true },
  emailCardColor: { type: 'string', nullable: true },
  emailTextColor: { type: 'string', nullable: true },
  emailHeadingColor: { type: 'string', nullable: true },
  emailFont: { type: 'string', values: ['inter', 'system', 'helvetica', 'georgia', 'roboto', 'lato', 'merriweather'], nullable: true },
  adminLocale: { type: 'locale', nullable: true },
  timezone: { type: 'string', default: 'UTC' },
  weightUnit: { type: 'string', values: ['g', 'kg', 'lb', 'oz'], default: 'lb' },
  unitSystem: { type: 'string', values: ['metric', 'imperial'], default: 'imperial' },
  sendConsumerTransactionalEmails: { type: 'boolean', default: true },
  sendSellerTransactionalEmails: { type: 'boolean', default: true },
  invoiceRequestWindowDays: { type: 'integer', default: 90 },
  sendInvoiceEmail: { type: 'boolean', default: true },
  autoIssueInvoices: { type: 'boolean', default: false },
  defaultCommissionTaxRate: { type: 'decimal', default: '0' },
  autoApproveSellers: { type: 'boolean', default: false },
  autoApproveSellerProducts: { type: 'boolean', default: false },
  sellerDigitalAssetsEnabled: { type: 'boolean', default: false },
  sellerDigitalAssetContentTypes: { type: 'string', list: true, default: ['application/pdf', 'application/epub+zip', 'application/zip', 'application/x-7z-compressed', 'application/gzip', 'application/json', 'text/plain', 'text/csv', 'audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/flac', 'audio/ogg', 'audio/wav', 'audio/x-wav', 'audio/midi', 'video/mp4', 'video/webm', 'video/quicktime', 'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/tiff'] },
  reviewSellerDigitalAssetChanges: { type: 'boolean', default: true },
  sellerOptionAdditions: { type: 'string', values: ['none', 'values', 'types_and_values'], default: 'none' },
  payoutProvider: { type: 'className', family: 'PayoutProvider', nullable: true },
  defaultPayoutsScheduleInterval: { type: 'string', values: ['daily', 'weekly', 'biweekly', 'monthly', 'manual'], default: 'monthly' },
  defaultMinimumPayoutAmount: { type: 'decimal', default: '0' },
  guestCheckout: { type: 'boolean', default: true },
  storefrontAccess: { type: 'string', values: ['public', 'prices_hidden', 'login_required', 'company_required'], default: 'public' },
  companyRegistration: { type: 'boolean', default: false },
  autoApproveCompanies: { type: 'boolean', default: false },
  requireCustomerEmailConfirmation: { type: 'boolean', default: false },
  customerEmailConfirmationRequiredSince: { type: 'string', nullable: true },
  storefrontUrl: { type: 'string', nullable: true },
  specialInstructionsEnabled: { type: 'boolean', default: false },
  alwaysIncludeConfirmStep: { type: 'boolean', default: false },
  stockReservationTtlMinutes: { type: 'integer', default: 10 },
  captureMethod: { type: 'string', values: ['checkout', 'on_dispatch', 'manual'], default: 'checkout' },
  stockReservationsEnabled: { type: 'boolean', default: true },
  taxUsingShipAddress: { type: 'boolean', default: true },
  pricingProvider: { type: 'string', default: 'internal' },
  inventoryProvider: { type: 'string', default: 'internal' },
  pricingProviderFailurePolicy: { type: 'string', values: ['fallback', 'strict'], default: 'strict' },
  inventoryProviderFailurePolicy: { type: 'string', values: ['fallback', 'strict'], default: 'fallback' },
  trackInventoryLevels: { type: 'boolean', default: true },
  lowStockThreshold: { type: 'integer', default: 5 },
  abandonedCartAfterHours: { type: 'integer', default: 24 },
  showProductsWithoutPrice: { type: 'boolean', default: false },
  disableSkuValidation: { type: 'boolean', default: false },
  trackPriceHistory: { type: 'boolean', default: true },
  priceHistoryRetentionDays: { type: 'integer', default: 30 },
  companyFieldEnabled: { type: 'boolean', default: false },
  addressRequiresCompany: { type: 'boolean', default: false },
  addressRequiresPhone: { type: 'boolean', default: false },
  limitDigitalDownloadCount: { type: 'boolean', default: true },
  limitDigitalDownloadDays: { type: 'boolean', default: true },
  digitalAssetAuthorizedClicks: { type: 'integer', default: 5 },
  digitalAssetAuthorizedDays: { type: 'integer', default: 7 },
  digitalAssetLinkExpireTime: { type: 'integer', default: 300 },
  giftCardDefaultValidityDays: { type: 'integer', nullable: true },
  orderRoutingStrategy: { type: 'className', family: 'Strategy', default: 'rules' },
  documentNumberFormat: { type: 'string', values: ['sequential', 'random'], default: 'sequential' },
  orderNumberPrefix: { type: 'string', default: 'R' },
  orderNumberSuffix: { type: 'string', default: '' },
  orderNumberSequenceStart: { type: 'integer', default: 1001 },
  signingPrivateKey: { type: 'secret' },
} as const satisfies Declarations

/** The settings of a store. Add your own by declaration merging. */
export interface StorePreferences extends PreferencesOf<typeof STORE_PREFERENCES> {}
