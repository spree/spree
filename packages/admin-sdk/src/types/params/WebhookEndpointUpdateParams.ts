// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type WebhookEndpointUpdateParams = {
  /** A label shown in the dashboard list. */
  name?: string | null
  /** HTTPS destination URL. It cannot resolve to a private IP address outside development. */
  url?: string
  /** Defaults to true on create. Prefer the disable and enable endpoints to pause one. */
  active?: boolean
  /**
   * Event names this endpoint receives. An empty list or `["*"]` subscribes to every event;
   * otherwise list exact names (`order.completed`) or patterns with `*` in place of a segment
   * (`order.*`, `*.created`). At most 200 entries of up to 100 characters. The caller needs the
   * read permission for every subject the list reaches (`read_orders` for `order.*`), so `*` needs
   * all of them.
   */
  subscriptions?: string[]
}
