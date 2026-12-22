// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type DataFeedCreateParams = {
  /** A type from the data feed types endpoint. */
  type: string
  name: string
  /**
   * The last part of the feed's storefront address. A random one is chosen when it is left out.
   * Changing it changes the address a shopping service must be given.
   */
  slug?: string
  /** Defaults to true. Turning a feed off deletes its files; turning it on generates them again. */
  active?: boolean
}
