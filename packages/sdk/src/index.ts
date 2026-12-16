// Main client

export type {
  Extended,
  Extension,
  ExtensionContext,
  RequestFn,
  RetryConfig,
  TimeZone,
} from '@spree/sdk-core'
// Request infrastructure (re-export from sdk-core)
export {
  type CodeInput,
  CountryCode,
  CurrencyCode,
  compareMoney,
  DimensionUnit,
  decimalPlaces,
  formatMoney,
  isDecimalString,
  isZeroMoney,
  LocaleCode,
  multiplyMoney,
  negateMoney,
  SpreeError,
  subtractMoney,
  sumMoney,
  WeightUnit,
} from '@spree/sdk-core'
export type { Client, ClientConfig } from './client'
export { createClient } from './client'
export type { StoreExtension } from './extensions'
export { defineStoreExtension } from './extensions'
export { isOrderGroup } from './order-group'
export type { RequestOptions, StoreExtensionContext, StoreRequestFn } from './request-options'
// Store client class (for advanced use / subclassing)
export { StoreClient } from './store-client'
// All types
export * from './types'
