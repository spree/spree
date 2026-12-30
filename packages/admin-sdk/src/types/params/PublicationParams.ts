// This file is auto-generated from the request schemas in docs/api-reference by `pnpm generate:params`. Do not edit directly.

export type PublicationParams = {
  /** An existing publication, in place of `channel_id`. */
  id?: string
  /** The channel to publish on. Cannot be changed afterwards. */
  channel_id?: string
  /** When the record goes live on the channel. Null means immediately. */
  published_at?: string | null
  /** When the record comes down from the channel. Null means never. */
  unpublished_at?: string | null
}
