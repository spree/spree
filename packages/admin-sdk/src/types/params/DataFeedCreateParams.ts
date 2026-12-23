// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type DataFeedCreateParams = {
  /** A type from the data feed types endpoint. A store has one feed of each type. */
  type: string
  name: string
  /**
   * The last part of the feed's storefront address. A new feed without one gets a random one; an
   * update without one keeps the current one. Changing it changes the address a shopping service
   * must be given.
   */
  slug?: string
  /**
   * A new feed is active unless this is false. Turning a feed off deletes its files; turning it on
   * generates them again.
   */
  active?: boolean
}
